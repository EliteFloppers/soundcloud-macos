param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Runtime = "win-x64"
)

$ErrorActionPreference = "Stop"
$Project = Join-Path $PSScriptRoot "WindowsApp\SoundCloud.Windows.csproj"
$Output = Join-Path $PSScriptRoot "build\windows\$Runtime"

if (-not (Test-Path $Project)) {
    throw "Windows project was not found: $Project"
}

$PublishArgs = @(
    "publish", $Project,
    "--configuration", "Release",
    "--runtime", $Runtime,
    "--self-contained", "true",
    "-p:PublishSingleFile=true",
    "-p:IncludeNativeLibrariesForSelfExtract=true",
    "-p:IncludeAllContentForSelfExtract=true",
    "-p:DebugType=None",
    "-p:DebugSymbols=false",
    "--output", $Output
)

& dotnet @PublishArgs

if ($LASTEXITCODE -ne 0) {
    throw "Windows publish failed with exit code $LASTEXITCODE"
}

Write-Host "Published SoundCloud for Windows to $Output"
