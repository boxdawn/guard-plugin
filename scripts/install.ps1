# SessionStart on Windows: put the guard build at
# $env:CLAUDE_PLUGIN_DATA\current\bdxguard.exe (see install.sh). Downloaded
# once per version from the boxdawn/guard GitHub release named below and used
# only if its sha256 matches the value pinned here. Uses the curl.exe and
# tar.exe that ship with Windows 10 and later. How hooks.json starts this from
# Git Bash or from PowerShell: see install.sh.
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { exit 0 }

$Version = '0.4.29'
$Build = 'f33e5c53b302efa0881f0b1f92f46962b41b5e37'
$Sum = '189b7d22788490c2406fb3e3440696aae082026713e01bda28b00fd899806ff6'

# Windows on Arm runs the x64 build under emulation.
if ($env:PROCESSOR_ARCHITECTURE -notin @('AMD64', 'ARM64')) {
    [Console]::Error.WriteLine("boxdawn guard: no build for $env:PROCESSOR_ARCHITECTURE"); exit 1
}
$data = $env:CLAUDE_PLUGIN_DATA
$dst = Join-Path $data 'current'
$dstId = Join-Path $dst 'BUILD_ID'
$installed = (Test-Path $dstId) -and ((Get-Content -Raw $dstId).Trim() -eq $Build)
# A session opened before an update runs this script again from the older
# plugin folder. It must not put its older build over a newer one, so a build
# in place with a strictly newer VERSION is left alone.
$dstVer = Join-Path $dst 'VERSION'
if (-not $installed -and (Test-Path $dstVer) -and (Test-Path (Join-Path $dst 'bdxguard.exe'))) {
    try { $installed = [version]((Get-Content -Raw $dstVer).Trim()) -gt [version]$Version } catch { $installed = $false }
}
if (-not $installed) {
    New-Item -ItemType Directory -Force $data | Out-Null
    $tmp = Join-Path $data "download.$PID"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    New-Item -ItemType Directory $tmp | Out-Null
    try {
        $archive = Join-Path $tmp 'build.tar.gz'
        $url = "https://github.com/boxdawn/guard/releases/download/v$Version/bdxguard-windows-x64.tar.gz"
        & "$env:SystemRoot\System32\curl.exe" -fsSL --proto '=https' --tlsv1.2 --retry 2 -o $archive $url
        if ($LASTEXITCODE -ne 0) { throw "download failed ($LASTEXITCODE)" }
        if ((Get-FileHash -Algorithm SHA256 $archive).Hash.ToLower() -ne $Sum) {
            throw 'downloaded build does not match its pinned sha256; not installed'
        }
        $unpacked = Join-Path $tmp 'build'
        New-Item -ItemType Directory $unpacked | Out-Null
        & "$env:SystemRoot\System32\tar.exe" -xzf $archive -C $unpacked
        if ($LASTEXITCODE -ne 0) { throw "unpack failed ($LASTEXITCODE)" }
        if ((Get-Content -Raw (Join-Path $unpacked 'BUILD_ID')).Trim() -ne $Build) { throw 'unexpected build id' }
        $old = "$dst.old"
        if (Test-Path $old) { Remove-Item -Recurse -Force $old }
        if (Test-Path $dst) { Move-Item $dst $old }
        Move-Item $unpacked $dst
        if (Test-Path $old) { Remove-Item -Recurse -Force $old }
    } catch {
        [Console]::Error.WriteLine("boxdawn guard: $($_.Exception.Message)"); exit 1
    } finally {
        if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    }
}

# With `undo` on (unless turned off), the first snapshot of the project, also in
# the background. A drive root is never a project, and without its `\` it would name another folder.
if ($env:CLAUDE_PLUGIN_OPTION_UNDO -notin @('false', '0', 'no') -and $env:CLAUDE_PROJECT_DIR -and
    $env:CLAUDE_PROJECT_DIR.TrimEnd('\').Length -gt 2) {
    Start-Process -FilePath (Join-Path $dst 'bdxguard.exe') -ArgumentList @('undo-start', "`"$($env:CLAUDE_PROJECT_DIR.TrimEnd('\'))`"") -WindowStyle Hidden
}
# Copies of projects not used for 30 days go, with undo on or off.
if (Test-Path (Join-Path $env:CLAUDE_PLUGIN_DATA 'undo')) {
    Start-Process -FilePath (Join-Path $dst 'bdxguard.exe') -ArgumentList 'undo-clean' -WindowStyle Hidden
}

# With an API key in the plugin's settings, fetch the signed rules in the
# background (the session does not wait). Without one this opens no connection.
if ($env:CLAUDE_PLUGIN_OPTION_API_KEY) {
    Start-Process -FilePath (Join-Path $dst 'bdxguard.exe') -ArgumentList 'fetch-rules' -WindowStyle Hidden
}
