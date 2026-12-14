using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Globalization;
using BepInEx;
using BepInEx.Unity.IL2CPP;
using BepInEx.Logging;
using HarmonyLib;

namespace EoUserMods.Account
{
    // Independent implementation of the EriMods mobile login bridge.
    // The app writes the short-lived Innersloth JWT to its private files directory.
    [BepInPlugin(PluginId, "UserMods Innersloth Login", "1.0.0")]
    public sealed class Plugin : BasePlugin
    {
        private const string PluginId = "com.eouser.usermods.innersloth-login";
        private const string GoogleClientId = "229679017402-kjalm0imngijq5q4vhesmsvqqgm2h5t7.apps.googleusercontent.com";
        private const string TokenFileName = "erikore-login-innersloth.txt";
        private const string BirthDateFileName = "usermods-birth-date.txt";

        private static Plugin? _instance;
        private static string? _tokenPath;
        private static string? _lastReportedProblem;
        private static Harmony? _googleHarmony;
        private static readonly object GoogleHookLock = new object();
        private static readonly HashSet<MethodBase> PatchedGoogleMethods = new HashSet<MethodBase>();
        private static AssemblyLoadEventHandler? _googleAssemblyLoadHandler;
        private static EosLoginLogListener? _eosLoginLogListener;
        private static volatile bool _waitingForEosResponse;

        public override void Load()
        {
            _instance = this;
            var harmony = new Harmony(PluginId);
            _googleHarmony = harmony;

            // GooglePlayGames assemblies are often loaded only after the game
            // initializes Unity services. Retry hook installation when that happens.
            if (_googleAssemblyLoadHandler != null)
                AppDomain.CurrentDomain.AssemblyLoad -= _googleAssemblyLoadHandler;
            _googleAssemblyLoadHandler = (_, args) =>
            {
                var assemblyName = args.LoadedAssembly.GetName().Name ?? string.Empty;
                if (assemblyName.IndexOf("GooglePlayGames", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    AuthLog("INFO", "Biblioteca Google Play Games carregada: " + assemblyName +
                        "; repetindo instalação das interceptações.");
                    InstallGoogleTokenHooks(harmony);
                    InstallEosDiagnosticHooks(harmony);
                }
            };
            AppDomain.CurrentDomain.AssemblyLoad += _googleAssemblyLoadHandler;

            if (_eosLoginLogListener == null)
            {
                _eosLoginLogListener = new EosLoginLogListener();
                Logger.Listeners.Add(_eosLoginLogListener);
            }

            AuthLog("INFO", "=== DIAGNÓSTICO DE AUTENTICAÇÃO INICIADO ===");
            AuthLog("INFO", "Plugin carregado: SIM");
            InstallBirthDateBridge(harmony);

            try
            {
                _tokenPath = Path.Combine(PrivateFilesDirectory(), TokenFileName);
                AuthLog("INFO", "Diretório privado resolvido; arquivo de diagnóstico e token usam o filesDir do processo.");
                AuthLog("INFO", "Arquivo de token encontrado: " + (File.Exists(_tokenPath) ? "SIM" : "NÃO"));
            }
            catch (Exception error)
            {
                AuthLog("ERROR", "FALHA ao localizar diretório privado: " + error.GetType().Name);
            }

            // Follow CriCri Mods: intercept only GetIdToken and observe the game's
            // real EOS flow. Never manufacture Google Authenticate success or mutate
            // EOS account/login state.
            InstallGoogleTokenHooks(harmony);
            InstallEosDiagnosticHooks(harmony);
        }

        private static void InstallGoogleTokenHooks(Harmony harmony)
        {
            InstallGoogleTokenHook(harmony, "GooglePlayGames.PlayGamesPlatform");
            InstallGoogleTokenHook(harmony, "GooglePlayGames.Android.AndroidClient");
            InstallGoogleTokenHook(harmony, "GooglePlayGames.Android.AndroidTokenClient");
        }

        private static void InstallGoogleTokenHook(Harmony harmony, string typeName)
        {
            try
            {
                var owner = AccessTools.TypeByName(typeName);
                if (owner == null)
                {
                    AuthLog("INFO", "Tipo Google Play Games ainda não carregado: " + typeName +
                        "; aguardando AssemblyLoad.");
                    return;
                }

                var prefix = typeof(Plugin).GetMethod(nameof(DeliverToken),
                    BindingFlags.NonPublic | BindingFlags.Static);
                if (prefix == null)
                {
                    AuthLog("ERROR", "Prefix DeliverToken não encontrado por reflection.");
                    return;
                }

                var targets = owner.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                                               BindingFlags.Instance | BindingFlags.Static)
                    .Where(method => method.Name == "GetIdToken" &&
                                    method.ReturnType == typeof(string))
                    .ToArray();
                if (targets.Length == 0)
                {
                    AuthLog("WARN", "Método string GetIdToken ainda não encontrado em " + typeName + ".");
                    return;
                }

                foreach (var target in targets)
                {
                    lock (GoogleHookLock)
                    {
                        if (PatchedGoogleMethods.Contains(target))
                            continue;
                        harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                        PatchedGoogleMethods.Add(target);
                    }
                    AuthLog("INFO", "Interceptação instalada: " + typeName +
                        ".GetIdToken | método=" + target.ToString() +
                        " | parâmetros=" + target.GetParameters().Length + ".");
                }
            }
            catch (Exception error)
            {
                AuthLog("ERROR", "Falha ao preparar " + typeName + ".GetIdToken: " + error.GetType().Name);
            }
        }

        private static void InstallBirthDateBridge(Harmony harmony)
        {
            try
            {
                var ageType = AppDomain.CurrentDomain.GetAssemblies()
                    .SelectMany(SafeGetTypes)
                    .FirstOrDefault(type => string.Equals(type.Name, "PlayerAgeData", StringComparison.Ordinal));
                // Patch PlayerData independently: OnLoadComplete is the point after
                // the saved PlayerAgeData JSON has been decrypted and assigned.
                InstallPlayerDataAgeBridge(harmony);
                if (ageType == null)
                {
                    _instance?.Log.LogWarning("[age] tipo PlayerAgeData não encontrado no carregamento inicial; ponte pós-PlayerData mantida para diagnóstico.");
                    return;
                }

                _instance?.Log.LogInfo("[age] PlayerAgeData encontrado: " + ageType.FullName);
                var methods = ageType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                                                 BindingFlags.Instance | BindingFlags.Static);
                var patched = 0;
                foreach (var method in methods)
                {
                    if (method.IsStatic || method.IsAbstract || method.ContainsGenericParameters)
                        continue;
                    var name = method.Name;
                    var isLoad = name.IndexOf("load", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 name.IndexOf("deserialize", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 name.IndexOf("initialize", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 name.IndexOf("decrypt", StringComparison.OrdinalIgnoreCase) >= 0;
                    var isSave = name.IndexOf("save", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 name.IndexOf("serialize", StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 name.IndexOf("encrypt", StringComparison.OrdinalIgnoreCase) >= 0;
                    if (!isLoad && !isSave)
                        continue;
                    try
                    {
                        var postfix = typeof(Plugin).GetMethod(nameof(ApplyBirthDatePostfix),
                            BindingFlags.NonPublic | BindingFlags.Static);
                        var prefix = isSave ? typeof(Plugin).GetMethod(nameof(ApplyBirthDatePrefix),
                            BindingFlags.NonPublic | BindingFlags.Static) : null;
                        harmony.Patch(method,
                            prefix: prefix == null ? null : new HarmonyMethod(prefix),
                            postfix: postfix == null ? null : new HarmonyMethod(postfix));
                        patched++;
                    }
                    catch (Exception error)
                    {
                        _instance?.Log.LogWarning("[age] não foi possível interceptar " + name + ": " + error.GetType().Name);
                    }
                }

                // Alguns modelos são inicializados pelo construtor e não expõem Load().
                foreach (var constructor in ageType.GetConstructors(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
                {
                    try
                    {
                        var postfix = typeof(Plugin).GetMethod(nameof(ApplyBirthDatePostfix),
                            BindingFlags.NonPublic | BindingFlags.Static);
                        if (postfix != null)
                        {
                            harmony.Patch(constructor, postfix: new HarmonyMethod(postfix));
                            patched++;
                        }
                    }
                    catch { }
                }

                _instance?.Log.LogInfo("[age] interceptações instaladas em PlayerAgeData: " + patched);
            }
            catch (Exception error)
            {
                _instance?.Log.LogWarning("[age] falha ao preparar integração de nascimento: " + error.GetType().Name);
            }
        }

        private static void InstallPlayerDataAgeBridge(Harmony harmony)
        {
            try
            {
                var postfix = typeof(Plugin).GetMethod(nameof(ApplyPlayerDataBirthDatePostfix),
                    BindingFlags.NonPublic | BindingFlags.Static);
                var playerDataType = AccessTools.TypeByName("AmongUs.Data.Player.PlayerData") ??
                    AppDomain.CurrentDomain.GetAssemblies().SelectMany(SafeGetTypes)
                        .FirstOrDefault(type => type.Name == "PlayerData");

                if (playerDataType == null)
                {
                    _instance?.Log.LogWarning("[age] PlayerData não encontrado na inicialização; usando o hook de DataManager.Player como alternativa.");
                }
                else
                {
                    var targets = playerDataType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                                                            BindingFlags.Instance)
                        .Where(method => method.Name == "OnLoadComplete" && method.GetParameters().Length == 0)
                        .ToArray();
                    if (targets.Length == 0 || postfix == null)
                        _instance?.Log.LogWarning("[age] PlayerData.OnLoadComplete não encontrado; usando o hook de DataManager.Player.");
                    else
                    {
                        foreach (var target in targets)
                            harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                        _instance?.Log.LogInfo("[age] Ponte instalada após PlayerData.OnLoadComplete: " + targets.Length);
                    }
                }

                // DataManager.Player is the exact getter seen in the game's load stack.
                // It applies the DOB after ForceLoad/decryption and before returning to callers.
                var dataManager = AccessTools.TypeByName("AmongUs.Data.DataManager");
                var playerProperty = dataManager == null ? null : AccessTools.Property(dataManager, "Player");
                var playerGetter = playerProperty?.GetGetMethod(true);
                var dataPostfix = typeof(Plugin).GetMethod(nameof(ApplyDataManagerPlayerAgePostfix),
                    BindingFlags.NonPublic | BindingFlags.Static);
                if (playerGetter != null && dataPostfix != null)
                {
                    harmony.Patch(playerGetter, postfix: new HarmonyMethod(dataPostfix));
                    _instance?.Log.LogInfo("[age] Ponte instalada em DataManager.get_Player.");
                }
                else
                {
                    _instance?.Log.LogError("[age] DataManager.get_Player não encontrado; nenhuma ponte de fallback instalada.");
                }
            }
            catch (Exception error)
            {
                _instance?.Log.LogError("[age] Falha ao instalar ponte pós-carregamento de PlayerData: " + error.GetType().Name);
            }
        }

        private static void ApplyDataManagerPlayerAgePostfix(object __result)
        {
            if (__result == null) return;
            ApplyPlayerDataBirthDatePostfix(__result);
        }

        private static void ApplyPlayerDataBirthDatePostfix(object __instance)
        {
            if (__instance == null || !ReadUserBirthDate().HasValue) return;

            try
            {
                const BindingFlags flags = BindingFlags.Public | BindingFlags.NonPublic |
                                           BindingFlags.Instance | BindingFlags.IgnoreCase;
                var members = __instance.GetType().GetMembers(flags)
                    .Where(member => member is FieldInfo || member is PropertyInfo)
                    .ToArray();
                foreach (var member in members)
                {
                    try
                    {
                        var declaredType = member is FieldInfo field ? field.FieldType :
                            ((PropertyInfo)member).PropertyType;
                        if (declaredType.Name != "PlayerAgeData" &&
                            !member.Name.Contains("Age", StringComparison.OrdinalIgnoreCase))
                            continue;

                        var value = member is FieldInfo f ? f.GetValue(__instance) :
                            ((PropertyInfo)member).GetGetMethod(true) != null
                                ? ((PropertyInfo)member).GetValue(__instance) : null;
                        if (value != null && value.GetType().Name == "PlayerAgeData")
                        {
                            _instance?.Log.LogInfo("[age] PlayerAgeData localizado em PlayerData." + member.Name +
                                                   " após a descriptografia.");
                            ApplyBirthDate(value);
                            return;
                        }
                    }
                    catch { }
                }

                _instance?.Log.LogError("[age] PlayerData.OnLoadComplete executou, mas nenhum membro PlayerAgeData foi localizado.");
            }
            catch (Exception error)
            {
                _instance?.Log.LogError("[age] Erro ao localizar PlayerAgeData em PlayerData: " + error.GetType().Name);
            }
        }

        private static Type[] SafeGetTypes(Assembly assembly)
        {
            try { return assembly.GetTypes(); }
            catch (ReflectionTypeLoadException error) { return error.Types.Where(type => type != null).Cast<Type>().ToArray(); }
            catch { return Array.Empty<Type>(); }
        }

        private static DateTime? ReadUserBirthDate()
        {
            try
            {
                var path = Path.Combine(PrivateFilesDirectory(), BirthDateFileName);
                if (!File.Exists(path)) return null;
                var raw = File.ReadAllText(path, Encoding.UTF8).Trim();
                if (!DateTime.TryParseExact(raw, "yyyy-MM-dd", CultureInfo.InvariantCulture,
                        DateTimeStyles.None, out var date))
                    return null;
                if (date.Date > DateTime.Today || date.Year < 1900) return null;
                return DateTime.SpecifyKind(date.Date, DateTimeKind.Unspecified);
            }
            catch { return null; }
        }

        private static void ApplyBirthDatePrefix(object __instance)
        {
            ApplyBirthDate(__instance);
        }

        private static void ApplyBirthDatePostfix(object __instance)
        {
            ApplyBirthDate(__instance);
        }

        private static void ApplyBirthDate(object instance)
        {
            if (instance == null) return;
            var birthDate = ReadUserBirthDate();
            if (!birthDate.HasValue) return;

            try
            {
                var type = instance.GetType();
                const BindingFlags flags = BindingFlags.Public | BindingFlags.NonPublic |
                                           BindingFlags.Instance | BindingFlags.IgnoreCase;
                var appliedBirthDate = SetDateMember(instance, type, "dateOfBirth", birthDate.Value);
                // The save model also carries a last-set marker; keep it initialized.
                var appliedLatestSetDate = SetDateMember(instance, type, "latestSetDate", DateTime.UtcNow);
                if (appliedBirthDate)
                {
                    _instance?.Log.LogInfo("[age] dateOfBirth aplicada após o carregamento de PlayerData; latestSetDate=" +
                                            (appliedLatestSetDate ? "atualizada" : "não exposta como membro gravável") + ".");
                    return;
                }

                _instance?.Log.LogError("[age] PlayerAgeData existe, mas não encontrei membro gravável dateOfBirth compatível.");
            }
            catch (Exception error)
            {
                _instance?.Log.LogWarning("[age] não foi possível aplicar a data ao PlayerAgeData: " + error.GetType().Name);
            }
        }

        private static bool SetDateMember(object instance, Type type, string memberName, DateTime date)
        {
            const BindingFlags flags = BindingFlags.Public | BindingFlags.NonPublic |
                                       BindingFlags.Instance | BindingFlags.IgnoreCase;
            // IL2CPP can expose private members on a generated base class. Walk the
            // hierarchy instead of relying on GetFields/GetProperties on the leaf type.
            for (var current = type; current != null; current = current.BaseType)
            {
                var declaredFlags = flags | BindingFlags.DeclaredOnly;
                var property = current.GetProperties(declaredFlags).FirstOrDefault(item =>
                    item.Name.Equals(memberName, StringComparison.OrdinalIgnoreCase) &&
                    item.GetIndexParameters().Length == 0 && item.GetSetMethod(true) != null);
                if (property != null && TryConvertBirthDate(date, property.PropertyType, out var propertyValue))
                {
                    property.SetValue(instance, propertyValue);
                    return true;
                }

                var field = current.GetFields(declaredFlags).FirstOrDefault(item =>
                    item.Name.Equals(memberName, StringComparison.OrdinalIgnoreCase) && !item.IsInitOnly);
                if (field != null && TryConvertBirthDate(date, field.FieldType, out var fieldValue))
                {
                    field.SetValue(instance, fieldValue);
                    return true;
                }
            }
            return false;
        }

        private static bool TryConvertBirthDate(DateTime date, Type targetType, out object value)
        {
            value = date;
            var actualType = Nullable.GetUnderlyingType(targetType) ?? targetType;
            if (actualType == typeof(DateTime)) { value = date; return true; }
            if (actualType == typeof(string))
            {
                value = date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                return true;
            }
            if (actualType == typeof(DateTimeOffset)) { value = new DateTimeOffset(date); return true; }

            // Some IL2CPP interop builds expose System.DateTime as the generated
            // Il2CppSystem.DateTime wrapper. Avoid a compile-time dependency on a
            // particular interop package and construct it through reflection.
            if (actualType.Name == "DateTime" &&
                actualType.Namespace != null &&
                actualType.Namespace.StartsWith("Il2CppSystem", StringComparison.Ordinal))
            {
                try
                {
                    var parse = actualType.GetMethod("Parse", BindingFlags.Public | BindingFlags.Static,
                        null, new[] { typeof(string) }, null);
                    if (parse != null)
                    {
                        var parsed = parse.Invoke(null, new object[]
                        {
                            date.ToString("yyyy-MM-dd'T'00:00:00", CultureInfo.InvariantCulture)
                        });
                        if (parsed != null) { value = parsed; return true; }
                    }
                }
                catch { }

                try
                {
                    var ticksConstructor = actualType.GetConstructor(new[] { typeof(long) });
                    if (ticksConstructor != null)
                    {
                        value = ticksConstructor.Invoke(new object[] { date.Ticks });
                        return true;
                    }
                }
                catch { }

                try
                {
                    var dateConstructor = actualType.GetConstructor(new[]
                    {
                        typeof(int), typeof(int), typeof(int)
                    });
                    if (dateConstructor != null)
                    {
                        value = dateConstructor.Invoke(new object[] { date.Year, date.Month, date.Day });
                        return true;
                    }
                }
                catch { }
            }
            return false;
        }

        // Read-only lifecycle diagnostics matching CriCri's EOSManager hooks.
        // These hooks only record which branch the game takes; they never change it.
        private static readonly HashSet<MethodBase> PatchedEosMethods = new HashSet<MethodBase>();

        private static void InstallEosDiagnosticHooks(Harmony harmony)
        {
            try
            {
                var eosType = AccessTools.TypeByName("EOSManager");
                if (eosType == null)
                {
                    AuthLog("WARN", "EOSManager ainda não está disponível para diagnóstico.");
                    return;
                }

                var names = new[]
                {
                    "OnGoogleAuthenticated",
                    "LoginWithCorrectPlatformImpl",
                    "BeginLoginFlowWithDeviceID",
                    "EndFinalPartsOfLoginFlowFullAccount",
                    "EndFinalPartsOfLoginFlowTempAccount",
                    "BeginMergeGuestAccountFlow",
                    "OnAuthExpirationCallback"
                };

                foreach (var name in names)
                {
                    var targets = eosType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                                                     BindingFlags.Instance | BindingFlags.Static)
                        .Where(method => method.Name == name && !method.IsAbstract &&
                                         !method.ContainsGenericParameters)
                        .ToArray();
                    if (targets.Length == 0)
                    {
                        AuthLog("WARN", "EOSManager." + name + " não encontrado nesta versão do jogo.");
                        continue;
                    }

                    foreach (var target in targets)
                    {
                        lock (GoogleHookLock)
                        {
                            if (PatchedEosMethods.Contains(target)) continue;
                            var prefix = typeof(Plugin).GetMethod(nameof(LogEosFlowPrefix),
                                BindingFlags.NonPublic | BindingFlags.Static);
                            if (prefix == null) continue;
                            harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                            PatchedEosMethods.Add(target);
                        }
                    }
                    AuthLog("INFO", "Diagnóstico EOS instalado: EOSManager." + name +
                        " (" + targets.Length + " método(s)); somente leitura.");
                }
            }
            catch (Exception error)
            {
                AuthLog("ERROR", "Falha ao instalar diagnóstico EOS: " + error.GetType().Name);
            }
        }

        private static void LogEosFlowPrefix(MethodBase __originalMethod, object[] __args)
        {
            var name = __originalMethod?.Name ?? "método desconhecido";
            if (name == "OnGoogleAuthenticated" && __args != null && __args.Length > 0)
                AuthLog("INFO", "EOSManager.OnGoogleAuthenticated recebeu SignInStatus=" +
                    (__args[0]?.ToString() ?? "null") + ".");
            else
                AuthLog("INFO", "Fluxo EOS: EOSManager." + name + " foi chamado.");
        }

        // Mirrors CriCri Mods: observe the game's own EOS result instead of patching
        // EOS internals or manufacturing a successful login state.
        private sealed class EosLoginLogListener : ILogListener
        {
            public LogLevel LogLevelFilter => LogLevel.All;

            public void LogEvent(object sender, LogEventArgs e)
            {
                if (!_waitingForEosResponse || e?.Source == null ||
                    !string.Equals(e.Source.SourceName, "Unity", StringComparison.Ordinal))
                    return;

                var message = e.Data?.ToString();
                const string marker = "Connect platform Login Callback ";
                var index = message == null ? -1 : message.IndexOf(marker, StringComparison.Ordinal);
                if (index < 0)
                    return;

                var result = message.Substring(index + marker.Length).Trim();
                _waitingForEosResponse = false;
                if (result.StartsWith("Success", StringComparison.Ordinal) ||
                    result.StartsWith("InvalidUser", StringComparison.Ordinal))
                    AuthLog("INFO", "Epic aceitou a autenticação da plataforma: " + result);
                else if (result.StartsWith("NoConnection", StringComparison.Ordinal) ||
                         result.StartsWith("TimedOut", StringComparison.Ordinal) ||
                         result.StartsWith("NetworkDisconnected", StringComparison.Ordinal) ||
                         result.StartsWith("ServiceFailure", StringComparison.Ordinal) ||
                         result.StartsWith("TooManyRequests", StringComparison.Ordinal) ||
                         result.StartsWith("Canceled", StringComparison.Ordinal))
                    AuthLog("WARN", "Epic não concluiu o login por possível falha de rede: " + result);
                else
                    AuthLog("ERROR", "Epic recusou ou não reconheceu a credencial: " + result);
            }

            public void Dispose() { }
        }

        private static readonly object AuthLogLock = new object();

        // Persist authentication diagnostics separately from BepInEx LogOutput.log.
        // The Android Logs screen reads this file directly through MainActivity.
        private static void AuthLog(string level, string message)
        {
            var line = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture) +
                       " [UserMods Auth][" + level + "] " + message;
            try
            {
                lock (AuthLogLock)
                {
                    var path = Path.Combine(PrivateFilesDirectory(), "usermods-auth.log");
                    Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                    File.AppendAllText(path, line + Environment.NewLine, Encoding.UTF8);
                    var info = new FileInfo(path);
                    if (info.Length > 512 * 1024)
                    {
                        var tail = File.ReadAllLines(path).TakeLast(1500);
                        File.WriteAllLines(path, tail, Encoding.UTF8);
                    }
                }
            }
            catch (Exception error)
            {
                _instance?.Log.LogWarning("[UserMods Auth] Não foi possível persistir diagnóstico: " + error.GetType().Name);
            }

            if (_instance == null) return;
            if (level == "ERROR") _instance.Log.LogError(line);
            else if (level == "WARN") _instance.Log.LogWarning(line);
            else _instance.Log.LogInfo(line);
        }

        private static string PrivateFilesDirectory()
        {
            // FusionCore runs the game inside the host app process. Resolve that app's
            // private files directory the same way as the EriMods mobile bridge.
            var commandLine = File.ReadAllText("/proc/self/cmdline");
            var processName = commandLine.Split('\0', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
            if (string.IsNullOrWhiteSpace(processName))
                throw new InvalidOperationException("Nome do processo Android indisponível.");

            var separator = processName.IndexOf(':');
            if (separator >= 0)
                processName = processName.Substring(0, separator);

            if (processName.Contains('/') || processName.Contains("..", StringComparison.Ordinal))
                throw new InvalidOperationException("Nome de pacote Android inválido.");

            return Path.Combine("/data/data", processName, "files");
        }

        private static bool HasInvokeMethod(Type type)
        {
            return type.GetMethod("Invoke", BindingFlags.Public | BindingFlags.Instance) != null;
        }

        private static void InstallPrefix(
            Harmony harmony,
            Type owner,
            Func<MethodInfo, bool> filter,
            string prefixName,
            string description)
        {
            try
            {
                var target = owner.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                                              BindingFlags.Instance | BindingFlags.Static)
                    .FirstOrDefault(filter);
                var prefix = typeof(Plugin).GetMethod(prefixName,
                    BindingFlags.NonPublic | BindingFlags.Static);

                if (target == null || prefix == null)
                {
                    AuthLog("ERROR", "INTERCEPTAÇÃO NÃO INSTALADA: " + description + ".");
                    return;
                }

                harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                AuthLog("INFO", "Interceptação instalada: " + description +
                    " | método=" + target.ToString() + " | parâmetros=" +
                    target.GetParameters().Length + ".");
            }
            catch (Exception error)
            {
                AuthLog("ERROR", "FALHA ao instalar interceptação " + description + ": " + error.GetType().Name);
            }
        }

        private enum TokenState
        {
            Missing, Malformed, WrongIssuer, WrongAudience, MissingExpiry, Expired, ReadError, Valid
        }

        private static TokenState ReadToken(out string token, out long expiry)
        {
            token = string.Empty;
            expiry = 0;

            try
            {
                var path = _tokenPath;
                if (string.IsNullOrEmpty(path) || !File.Exists(path))
                    return TokenState.Missing;

                token = File.ReadAllText(path, Encoding.UTF8).Trim();
                var pieces = token.Split('.');
                if (pieces.Length != 3)
                    return TokenState.Malformed;

                var payload = pieces[1].Replace('-', '+').Replace('_', '/');
                payload = payload.PadRight(payload.Length + ((4 - payload.Length % 4) % 4), '=');
                var json = Encoding.UTF8.GetString(Convert.FromBase64String(payload));

                using var document = JsonDocument.Parse(json);
                var root = document.RootElement;

                var issuer = root.TryGetProperty("iss", out var issuerElement)
                    ? issuerElement.GetString() : null;
                if (issuer != "accounts.google.com" && issuer != "https://accounts.google.com")
                    return TokenState.WrongIssuer;

                var validAudience = false;
                if (root.TryGetProperty("aud", out var audienceElement))
                {
                    if (audienceElement.ValueKind == JsonValueKind.String)
                        validAudience = audienceElement.GetString() == GoogleClientId;
                    else if (audienceElement.ValueKind == JsonValueKind.Array)
                        validAudience = audienceElement.EnumerateArray().Any(value =>
                            value.ValueKind == JsonValueKind.String && value.GetString() == GoogleClientId);
                }
                if (!validAudience)
                {
                    var receivedAudience = audienceElement.ValueKind == JsonValueKind.String
                        ? audienceElement.GetString()
                        : audienceElement.ValueKind == JsonValueKind.Array
                            ? string.Join(",", audienceElement.EnumerateArray()
                                .Where(value => value.ValueKind == JsonValueKind.String)
                                .Select(value => value.GetString()))
                            : audienceElement.ValueKind.ToString();
                    if (_lastReportedProblem != "aud:" + receivedAudience)
                    {
                        _lastReportedProblem = "aud:" + receivedAudience;
                        AuthLog("ERROR", "AUDIENCE DO TOKEN NÃO CONFERE. Recebida=" +
                            (receivedAudience ?? "(null)") + "; esperada=" + GoogleClientId + ". JWT não foi exibido.");
                    }
                    return TokenState.WrongAudience;
                }

                if (!root.TryGetProperty("exp", out var expiryElement) ||
                    !expiryElement.TryGetInt64(out expiry) || expiry <= 0)
                    return TokenState.MissingExpiry;

                if (expiry <= DateTimeOffset.UtcNow.ToUnixTimeSeconds())
                    return TokenState.Expired;

                return TokenState.Valid;
            }
            catch (Exception error)
            {
                token = string.Empty;
                expiry = 0;
                AuthLog("ERROR", "ERRO LENDO TOKEN: " + error.GetType().Name);
                return TokenState.ReadError;
            }
        }

        private static void ReportProblem(TokenState state)
        {
            var message = state switch
            {
                TokenState.Missing => "sem login da conta Innersloth salvo no app.",
                TokenState.Malformed => "token malformado: formato JWT incorreto.",
                TokenState.WrongIssuer => "emissor incorreto: esperado accounts.google.com.",
                TokenState.WrongAudience => "AUDIENCE INCORRETA: token emitido para outro cliente Google.",
                TokenState.MissingExpiry => "token sem validade exp (exp) reconhecível.",
                TokenState.Expired => "TOKEN EXPIRADO: entre novamente pela página da Innersloth.",
                TokenState.ReadError => "não foi possível ler ou interpretar o arquivo do token.",
                _ => string.Empty
            };

            if (message.Length == 0 || message == _lastReportedProblem)
                return;

            _lastReportedProblem = message;
            AuthLog("ERROR", "FALHA IDENTIFICADA: " + message);
        }

        private static bool DeliverToken(ref string __result)
        {
            AuthLog("INFO", "GetIdToken chamado pelo jogo; verificando credencial local.");
            var state = ReadToken(out var token, out var expiry);
            if (state != TokenState.Valid)
            {
                ReportProblem(state);
                // Invalid, expired or missing local credentials must never suppress
                // the game's own authentication path. Only a validated token is injected.
                return true;
            }

            __result = token;
            _waitingForEosResponse = true;
            _lastReportedProblem = null;
            AuthLog("INFO", "Token local validado e entregue ao cliente Google Play Games; JWT omitido. Expira às " +
                    DateTimeOffset.FromUnixTimeSeconds(expiry).ToLocalTime().ToString("HH:mm") + ".");
            return false;
        }

    }
}
