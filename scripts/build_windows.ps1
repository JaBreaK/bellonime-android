param(
    [switch]$PackageZip
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot

try {
    if ($env:RC -and -not (Test-Path $env:RC)) {
        Write-Host "==> Mengabaikan environment variable RC lama yang tidak ada: $env:RC"
        Remove-Item Env:RC -ErrorAction SilentlyContinue
    }

    if (-not (Get-Command nuget -ErrorAction SilentlyContinue)) {
        if (Test-Path 'W:\ENV\nuget\nuget.exe') {
            $env:Path = "W:\ENV\nuget;$env:Path"
        } else {
            throw 'nuget.exe tidak ditemukan di PATH. Pasang nuget.exe terlebih dahulu.'
        }
    }

    Write-Host '==> flutter pub get'
    flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Host '==> flutter analyze'
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $running = Get-Process -Name bellonime -ErrorAction SilentlyContinue
    if ($running) {
        Write-Host "==> Menutup bellonime.exe yang sedang berjalan..."
        $running | Stop-Process -Force
        Start-Sleep -Milliseconds 500
    }

    Write-Host '==> flutter build windows --release'
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $releaseDir = Join-Path $RepoRoot 'build\windows\x64\runner\Release'
    Write-Host "==> Build selesai: $releaseDir\bellonime.exe"

    if ($PackageZip) {
        $distDir = Join-Path $RepoRoot 'dist_windows'
        New-Item -ItemType Directory -Force -Path $distDir | Out-Null
        $zipPath = Join-Path $distDir 'bellonime-windows-x64-release.zip'
        if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
        Compress-Archive -Path (Join-Path $releaseDir '*') -DestinationPath $zipPath -CompressionLevel Optimal
        Write-Host "==> Portable ZIP siap: $zipPath"
    }
} finally {
    Pop-Location
}
