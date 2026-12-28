param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Runtime = "win-x64",
    [string]$OutputDirectory
)

$ErrorActionPreference = "Stop"
$Target = if ($Runtime -eq "win-arm64") { "aarch64-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $Folder = if ($Runtime -eq "win-x64") { "win-x64-current" } else { $Runtime }
    $OutputDirectory = "build\windows\$Folder"
}
$OutputTarget = if ([IO.Path]::IsPathRooted($OutputDirectory)) { $OutputDirectory } else { Join-Path $PSScriptRoot $OutputDirectory }
$Output = [IO.Path]::GetFullPath($OutputTarget)
if (-not (Get-Command cargo -ErrorAction SilentlyContinue) -and (Test-Path "$env:USERPROFILE\.cargo\bin\cargo.exe")) {
    $env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"
}
Push-Location -LiteralPath $PSScriptRoot
try {
    $Version = (Get-Content -LiteralPath VERSION -Raw).Trim()
    # Link the MSVC runtime into the portable build, including on ARM64.
    $StaticRuntime = "target.$Target.rustflags=['-C','target-feature=+crt-static']"
    cargo build --release --locked --target $Target --target-dir target --config $StaticRuntime
    if ($LASTEXITCODE -ne 0) { throw "Cargo failed building $Target (exit $LASTEXITCODE)" }
    $Executable = Get-Item -LiteralPath "target\$Target\release\SoundCloud.exe"
    if ($Executable.VersionInfo.ProductVersion -ne $Version -or $Executable.VersionInfo.FileVersion -ne "$Version.0") {
        throw "Windows executable version mismatch"
    }
    New-Item -ItemType Directory -Path $Output -Force | Out-Null
    $Destination = Join-Path $Output "SoundCloud.exe"
    Copy-Item -LiteralPath $Executable.FullName -Destination $Destination -Force
    Write-Host "SoundCloud $Version ($Target) -> $Destination"
} finally {
    Pop-Location
}
