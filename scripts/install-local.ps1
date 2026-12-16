[CmdletBinding()]
param(
    [string]$StateDir = (Join-Path $env:LOCALAPPDATA 'GeminiBridge'),
    [string]$Workspace = ''
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$backup = Join-Path $StateDir ('backups\local-' + (Get-Date -Format yyyyMMdd-HHmmss-fff))
function Install-BridgeFile([string]$Relative, [string]$Destination) {
    $source = Join-Path $repo $Relative
    $parent = Split-Path $Destination
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    if (Test-Path -LiteralPath $Destination) {
        $target = Get-Item -LiteralPath $Destination -Force
        if ($target.PSIsContainer -or ($target.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unexpected target $Destination" }
        if ((Get-FileHash -LiteralPath $source).Hash -eq (Get-FileHash -LiteralPath $Destination).Hash) { return }
        $saved = Join-Path $backup $Relative
        New-Item -ItemType Directory -Path (Split-Path $saved) -Force | Out-Null
        Copy-Item -LiteralPath $Destination -Destination $saved -ErrorAction Stop
        Write-Output "Backup $saved"
    }
    Copy-Item -LiteralPath $source -Destination $Destination -Force
    if ((Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath $Destination).Hash) { throw "Verification failed $Destination" }
}
foreach ($name in 'gb_review.py','gb_cache.py') {
    Install-BridgeFile "python_extras\$name" (Join-Path $StateDir $name)
}
foreach ($name in 'ocr.ps1','enhance.py','check.py') {
    Install-BridgeFile "vision\$name" (Join-Path $StateDir "vision\$name")
}
# Never replace an existing logon script or enable public access during installation.
Install-BridgeFile 'scripts\funnel-startup.ps1' (Join-Path $StateDir 'templates\funnel-startup.ps1')
if ($Workspace) {
    $Workspace = [IO.Path]::GetFullPath($Workspace)
    foreach ($name in 'net.py','网页检索.cmd','网页检索说明.md') {
        Install-BridgeFile "tools\web\$name" (Join-Path $Workspace $name)
    }
    Write-Output "Web tools installed in $Workspace. Registration and access policies unchanged."
}
