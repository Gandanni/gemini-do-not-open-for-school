# Gemini Bridge 开机自启（Tailscale Funnel 模式，地址固定）
$ErrorActionPreference = "Continue"
$exe      = if ($env:GB_EXE) { $env:GB_EXE } else { Join-Path $env:LOCALAPPDATA "GeminiBridge\install\bin\gemini-bridge.exe" }
$ts       = if ($env:TS_EXE) { $env:TS_EXE } else { "C:\Program Files\Tailscale\tailscale.exe" }
$logDir   = if ($env:GB_STATE_DIR) { Join-Path $env:GB_STATE_DIR "logs" } else { Join-Path $env:LOCALAPPDATA "GeminiBridge\logs" }
$origin   = $env:TS_ORIGIN  # 例：https://your-machine.your-tailnet.ts.net
$port     = if ($env:GB_PORT) { [int]$env:GB_PORT } else { 18080 }
$deskFile = [Environment]::GetFolderPath("Desktop") + "\Gemini-MCP地址.txt"

New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$out = Join-Path $logDir "serve-$stamp.out"
$err = Join-Path $logDir "serve-$stamp.err"

# 等 Tailscale 起来（开机时可能还没连上）
for ($i = 0; $i -lt 60; $i++) {
    $st = & $ts status 2>$null
    if ($st -and ($st -join "`n") -match "\d+\.\d+\.\d+\.\d+") { break }
    Start-Sleep -Seconds 2
}

# 确保 Funnel 开着
& $ts funnel --bg $port 2>$null | Out-Null
Start-Sleep -Seconds 3

# 启动 MCP 服务
$p = Start-Process -FilePath $exe -ArgumentList "serve","--origin",$origin,"--auth","secret-url" `
     -WorkingDirectory (if ($env:GB_STATE_DIR) { $env:GB_STATE_DIR } else { Join-Path $env:LOCALAPPDATA "GeminiBridge" }) `
     -RedirectStandardOutput $out -RedirectStandardError $err `
     -PassThru -WindowStyle Hidden

$endpoint = $null
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 1
    if (Test-Path $out) {
        $line = Get-Content $out -ErrorAction SilentlyContinue | Where-Object { $_ -match "MCP endpoint:" } | Select-Object -First 1
        if ($line) { $endpoint = ($line -split "MCP endpoint:",2)[1].Trim(); break }
    }
}

if ($endpoint) {
    $body = @"
Gemini Bridge MCP 地址（Tailscale Funnel · 固定地址，重启不变）
更新时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

$endpoint

粘贴到 Gemini -> 关联应用 -> + 自定义
（地址含密钥，等同密码，请勿外传）
"@
    $body | Set-Content -Path $deskFile -Encoding UTF8
}
