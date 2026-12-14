using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.ConfigureKestrel(options => options.Limits.MaxRequestBodySize = 100 * 1024 * 1024);
var app = builder.Build();

const long MaxDllBytes = 32L * 1024 * 1024;
var workerToken = Environment.GetEnvironmentVariable("DECOMPILER_WORKER_TOKEN");
var ilspy = Environment.GetEnvironmentVariable("ILSPYCMD_PATH") ?? "/root/.dotnet/tools/ilspycmd";

app.MapGet("/health", () => Results.Ok(new { status = "ok", service = "usermods-decompiler", decompiler = "ILSpyCmd" }));

app.MapPost("/v1/decompile", async (HttpRequest request, CancellationToken requestAborted) =>
{
    if (string.IsNullOrWhiteSpace(workerToken))
        return Results.Problem("Worker authentication is not configured.", statusCode: 503);

    var suppliedToken = request.Headers["X-Worker-Token"].ToString();
    var suppliedTokenBytes = System.Text.Encoding.UTF8.GetBytes(suppliedToken);
    var expectedTokenBytes = System.Text.Encoding.UTF8.GetBytes(workerToken);
    if (suppliedTokenBytes.Length != expectedTokenBytes.Length ||
        !CryptographicOperations.FixedTimeEquals(suppliedTokenBytes, expectedTokenBytes))
        return Results.Unauthorized();

    if (!request.HasFormContentType)
        return Results.BadRequest(new { error = "Expected multipart/form-data with a file field named 'dll'." });

    IFormCollection form;
    try { form = await request.ReadFormAsync(requestAborted); }
    catch { return Results.BadRequest(new { error = "Invalid multipart upload." }); }

    var file = form.Files.GetFile("dll");
    if (file is null || file.Length == 0)
        return Results.BadRequest(new { error = "DLL file is missing or empty." });
    if (file.Length > MaxDllBytes)
        return Results.BadRequest(new { error = "DLL exceeds the 32 MB limit." });

    var jobDir = Path.Combine(Path.GetTempPath(), "usermods-" + Guid.NewGuid().ToString("N"));
    var inputPath = Path.Combine(jobDir, "input.dll");
    var outputDir = Path.Combine(jobDir, "decompiled");
    Directory.CreateDirectory(jobDir);

    try
    {
        await using (var input = File.Create(inputPath))
            await file.CopyToAsync(input, requestAborted);

        // Validate the PE signature only. Never load or execute the uploaded assembly.
        await using (var stream = File.OpenRead(inputPath))
        {
            var header = new byte[2];
            if (await stream.ReadAsync(header, requestAborted) != 2 || header[0] != (byte)'M' || header[1] != (byte)'Z')
                return Results.BadRequest(new { error = "The uploaded file is not a valid PE/DLL file (MZ signature missing)." });
        }

        Directory.CreateDirectory(outputDir);
        var start = new ProcessStartInfo
        {
            FileName = ilspy,
            WorkingDirectory = jobDir,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        start.ArgumentList.Add("-p");
        start.ArgumentList.Add("-o");
        start.ArgumentList.Add(outputDir);
        start.ArgumentList.Add(inputPath);

        using var process = new Process { StartInfo = start };
        process.Start();
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(requestAborted);
        timeout.CancelAfter(TimeSpan.FromMinutes(2));
        var stdoutTask = process.StandardOutput.ReadToEndAsync(timeout.Token);
        var stderrTask = process.StandardError.ReadToEndAsync(timeout.Token);
        try { await process.WaitForExitAsync(timeout.Token); }
        catch (OperationCanceledException)
        {
            try { process.Kill(entireProcessTree: true); } catch { }
            return Results.Problem("Decompilation timed out or was cancelled.", statusCode: 408);
        }

        var stderr = await stderrTask;
        _ = await stdoutTask;
        if (process.ExitCode != 0)
            return Results.Problem("ILSpy could not decompile this DLL: " + Limit(stderr, 3000), statusCode: 422);

        var csproj = Directory.EnumerateFiles(outputDir, "*.csproj", SearchOption.AllDirectories).FirstOrDefault();
        var sourceFiles = Directory.EnumerateFiles(outputDir, "*.cs", SearchOption.AllDirectories).ToArray();
        if (csproj is null || sourceFiles.Length == 0)
            return Results.Problem("ILSpy finished but did not produce a C# project.", statusCode: 422);

        var zipPath = Path.Combine(jobDir, "decompiled-source.zip");
        ZipFile.CreateFromDirectory(outputDir, zipPath);
        var bytes = await File.ReadAllBytesAsync(zipPath, requestAborted);
        return Results.File(bytes, "application/zip", "decompiled-source.zip");
    }
    catch (OperationCanceledException) { return Results.Problem("Request cancelled.", statusCode: 408); }
    catch (Exception ex) { return Results.Problem("Decompiler worker error: " + Limit(ex.Message, 1000), statusCode: 500); }
    finally
    {
        try { Directory.Delete(jobDir, recursive: true); } catch { }
    }
});


// Compile AI-adapted C# source into a managed plugin assembly.
// The worker generates the project itself; uploaded project/build scripts are never executed.
app.MapPost("/v1/compile", async (HttpRequest request, CancellationToken requestAborted) =>
{
    if (string.IsNullOrWhiteSpace(workerToken))
        return Results.Problem("Worker authentication is not configured.", statusCode: 503);
    var supplied = System.Text.Encoding.UTF8.GetBytes(request.Headers["X-Worker-Token"].ToString());
    var expected = System.Text.Encoding.UTF8.GetBytes(workerToken);
    if (supplied.Length != expected.Length || !CryptographicOperations.FixedTimeEquals(supplied, expected))
        return Results.Unauthorized();
    if (!request.HasFormContentType)
        return Results.BadRequest(new { error = "Expected multipart/form-data with 'sources' ZIP and optional 'references' ZIP." });

    IFormCollection form;
    try { form = await request.ReadFormAsync(requestAborted); }
    catch { return Results.BadRequest(new { error = "Invalid multipart upload." }); }
    var sourceZip = form.Files.GetFile("sources");
    var refsZip = form.Files.GetFile("references");
    if (sourceZip is null || sourceZip.Length == 0 || sourceZip.Length > 20 * 1024 * 1024)
        return Results.BadRequest(new { error = "C# source ZIP is missing or exceeds 20 MB." });
    if (refsZip is not null && refsZip.Length > 70 * 1024 * 1024)
        return Results.BadRequest(new { error = "Reference assemblies ZIP exceeds 70 MB." });

    var job = Path.Combine(Path.GetTempPath(), "usermods-build-" + Guid.NewGuid().ToString("N"));
    var src = Path.Combine(job, "src");
    var refs = Path.Combine(job, "refs");
    var output = Path.Combine(job, "out");
    Directory.CreateDirectory(src);
    Directory.CreateDirectory(refs);
    Directory.CreateDirectory(output);
    try
    {
        await using (var stream = File.Create(Path.Combine(job, "sources.zip")))
            await sourceZip.CopyToAsync(stream, requestAborted);
        ExtractSafeZip(Path.Combine(job, "sources.zip"), src, ".cs", 500, 30 * 1024 * 1024);

        if (!Directory.EnumerateFiles(src, "*.cs", SearchOption.AllDirectories).Any())
            return Results.BadRequest(new { error = "The source archive contains no .cs files." });

        if (refsZip is not null && refsZip.Length > 0)
        {
            var refsZipPath = Path.Combine(job, "references.zip");
            await using (var stream = File.Create(refsZipPath))
                await refsZip.CopyToAsync(stream, requestAborted);
            ExtractSafeZip(refsZipPath, refs, ".dll", 500, 70 * 1024 * 1024);
        }

        var references = Directory.EnumerateFiles(refs, "*.dll", SearchOption.AllDirectories).ToArray();
        var referenceXml = string.Join("\n", references.Select((path, i) =>
            $"    <Reference Include=\"UserReference{i}\"><HintPath>{System.Security.SecurityElement.Escape(Path.GetRelativePath(job, path))}</HintPath><Private>false</Private></Reference>"));
        var project = $"""
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>netstandard2.1</TargetFramework>
    <LangVersion>latest</LangVersion>
    <Nullable>enable</Nullable>
    <ImplicitUsings>disable</ImplicitUsings>
    <GenerateAssemblyInfo>false</GenerateAssemblyInfo>
    <EnableDefaultCompileItems>true</EnableDefaultCompileItems>
    <TreatWarningsAsErrors>false</TreatWarningsAsErrors>
  </PropertyGroup>
  <ItemGroup>
{referenceXml}
  </ItemGroup>
</Project>
""";
        await File.WriteAllTextAsync(Path.Combine(job, "UserModsConverted.csproj"), project, requestAborted);

        var start = new ProcessStartInfo
        {
            FileName = "dotnet",
            WorkingDirectory = job,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        start.ArgumentList.Add("build");
        start.ArgumentList.Add("UserModsConverted.csproj");
        start.ArgumentList.Add("-c"); start.ArgumentList.Add("Release");
        start.ArgumentList.Add("-o"); start.ArgumentList.Add(output);
        start.ArgumentList.Add("--nologo");
        start.ArgumentList.Add("--verbosity"); start.ArgumentList.Add("quiet");
        start.ArgumentList.Add("--ignore-failed-sources");

        using var process = new Process { StartInfo = start };
        process.Start();
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(requestAborted);
        timeout.CancelAfter(TimeSpan.FromMinutes(3));
        var stdout = process.StandardOutput.ReadToEndAsync(timeout.Token);
        var stderr = process.StandardError.ReadToEndAsync(timeout.Token);
        try { await process.WaitForExitAsync(timeout.Token); }
        catch (OperationCanceledException)
        {
            try { process.Kill(entireProcessTree: true); } catch { }
            return Results.Problem("Compilation timed out or was cancelled.", statusCode: 408);
        }
        var log = (await stdout) + "\n" + (await stderr);
        if (process.ExitCode != 0)
            return Results.Json(new { success = false, error = "C# compilation failed. Missing Android/Among Us/FusionCore references or incompatible APIs may need to be supplied/fixed.", diagnostics = Limit(log, 12000), references = references.Length }, statusCode: 422);

        var dll = Path.Combine(output, "UserModsConverted.dll");
        if (!File.Exists(dll))
            return Results.Problem("Compiler exited successfully but did not produce the expected DLL.", statusCode: 500);
        return Results.File(await File.ReadAllBytesAsync(dll, requestAborted), "application/octet-stream", "UserModsConverted.dll");
    }
    catch (InvalidDataException ex) { return Results.BadRequest(new { error = Limit(ex.Message, 1000) }); }
    catch (OperationCanceledException) { return Results.Problem("Request cancelled.", statusCode: 408); }
    catch (Exception ex) { return Results.Problem("Compiler worker error: " + Limit(ex.Message, 1000), statusCode: 500); }
    finally { try { Directory.Delete(job, recursive: true); } catch { } }
});

static void ExtractSafeZip(string zipPath, string destination, string extension, int maxFiles, long maxBytes)
{
    using var archive = ZipFile.OpenRead(zipPath);
    long total = 0;
    var count = 0;
    foreach (var entry in archive.Entries)
    {
        if (string.IsNullOrEmpty(entry.Name)) continue;
        var normalized = entry.FullName.Replace((char)92, '/');
        if (normalized.StartsWith('/') || normalized.Split('/').Any(part => part == ".."))
            throw new InvalidDataException("Archive contains an unsafe path.");
        if (!normalized.EndsWith(extension, StringComparison.OrdinalIgnoreCase)) continue;
        if (++count > maxFiles) throw new InvalidDataException("Archive contains too many files.");
        total += entry.Length;
        if (total > maxBytes) throw new InvalidDataException("Archive expands beyond the allowed size.");
        var target = Path.GetFullPath(Path.Combine(destination, normalized));
        var root = Path.GetFullPath(destination) + Path.DirectorySeparatorChar;
        if (!target.StartsWith(root, StringComparison.Ordinal)) throw new InvalidDataException("Archive path escaped its destination.");
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        using var input = entry.Open();
        using var output = File.Create(target);
        input.CopyTo(output);
    }
}

app.Run();

static string Limit(string value, int max) => value.Length <= max ? value : value[..max];
