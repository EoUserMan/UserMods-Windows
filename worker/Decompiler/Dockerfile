# Build and runtime image for the isolated ILSpy worker.
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY Decompiler.csproj .
RUN dotnet restore Decompiler.csproj
COPY Program.cs .
RUN dotnet publish Decompiler.csproj -c Release -o /app/publish --no-restore

FROM mcr.microsoft.com/dotnet/sdk:10.0
ENV ASPNETCORE_URLS=http://0.0.0.0:8080
ENV DOTNET_CLI_TELEMETRY_OPTOUT=1
RUN dotnet tool install --tool-path /opt/dotnet-tools ilspycmd \
    && chmod -R a+rx /opt/dotnet-tools
ENV PATH="/opt/dotnet-tools:${PATH}"
ENV ILSPYCMD_PATH=/opt/dotnet-tools/ilspycmd
WORKDIR /app
COPY --from=build /app/publish .
EXPOSE 8080
USER 10001
ENTRYPOINT ["dotnet", "Decompiler.dll"]
