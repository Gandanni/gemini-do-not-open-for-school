# Gemini Bridge + Tailscale Funnel 开机自启（稳健版）
# 每一步都写日志，失败可定位

$ErrorActionPreference = "Continue"
$ProgressPreference    = "SilentlyContinue"

$ts       = if ($env:TS_EXE) { $env:TS_EXE } else { "C:\Program Files\Tailscale\tailscale.exe" }
$exe      = if ($env:GB_EXE) { $env:GB_EXE } else { Join-Path $env:LOCALAPPDATA "GeminiBridge\install\bin\gemini-bridge.exe" }
$workDir  = if ($env:GB_STATE_DIR) { $env:GB_STATE_DIR } else { Join-Path $env:LOCALAPPDATA "GeminiBridge" }
$logDir   = Join-Path $workDir "logs"
$logFile  = Join-Path $logDir "funnel_startup.log"
$origin   = $env:TS_ORIGIN  # 例：https://your-machine.your-tailnet.ts.net
$port     = if ($env:GB_PORT) { [int]$env:GB_PORT } else { 47645 }
$deskFile = [Environment]::GetFolderPath("Desktop") + "\Gemini-MCP地址.txt"

New-Item -ItemType Directory -Path $logDir -Force | Out-Null

function Log([string]$msg) {
    $line = "{0}  {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $msg
    try {
        [System.IO.File]::AppendAllText($logFile, $line + "`r`n", [System.Text.Encoding]::UTF8)
    } catch {
        Add-Content -Path ($logFile + ".fallback") -Value $line -Encoding UTF8
    }
}

if ($port -lt 1 -or $port -gt 65535) { throw 'Invalid GB_PORT' }
if (!(Test-Path -LiteralPath $ts) -or !(Test-Path -LiteralPath $exe)) { throw 'Missing Tailscale or Bridge executable' }
$env:GEMINI_BRIDGE_STATE_DIR = $workDir
Log '等待 Tailscale 就绪，最多约 10 分钟'
$until = (Get-Date).AddMinutes(10)
$ready = $false
do {
    try {
        $status = & $ts status --json 2>$null | Out-String | ConvertFrom-Json -ErrorAction Stop
        if ($status.BackendState -eq 'Running' -and $status.Self.Online -and $status.Self.DNSName) {
            $ready = $true
            break
        }
    } catch {}
    Start-Sleep -Seconds 5
} while ((Get-Date) -lt $until)
if (!$ready) { Log 'Tailscale 未就绪，请检查登录和网络'; exit 1 }
$expected = 'https://' + $status.Self.DNSName.TrimEnd('.')
if (!$origin) { $origin = $expected }
if ($origin -ne $expected -or $origin -notmatch '^https://[a-z0-9.-]+\.ts\.net$') {
    Log 'TS_ORIGIN 与本机 Tailscale 名称不匹配'
    exit 1
}
# ---------- 3. 启动 MCP 服务 ----------
Log "步骤3：启动 gemini-bridge serve"
$already = Test-NetConnection -ComputerName 127.0.0.1 -Port $port -InformationLevel Quiet -WarningAction SilentlyContinue
if ($already) {
    Log "    端口 $port 已在监听，跳过启动"
} else {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $out = Join-Path $logDir "serve-$stamp.out"
    $err = Join-Path $logDir "serve-$stamp.err"
    # 用 WMI Create 启动，父进程是 WmiPrvSE，脚本结束后服务不会被连带终止
    $cmdline = '"' + $exe + '" serve --origin ' + $origin + ' --auth secret-url --port ' + $port
    try {
        # WMI children do not inherit state-directory overrides.
        if ($env:GB_STATE_DIR) { throw 'Use inherited environment' }
        # Keep the bridge independent of the logon task without opening Windows Terminal.
        $startupInfo = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{
            ShowWindow = [uint16]0
        }
        $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
            ProcessStartupInformation = $startupInfo
            CommandLine      = $cmdline
            CurrentDirectory = $workDir
        }
        if ($res.ReturnValue -eq 0) { Log "    进程 PID=$($res.ProcessId)（WMI 分离启动）" }
        else { Log "    ✗ WMI 启动失败 ReturnValue=$($res.ReturnValue)，改用 Start-Process" ; throw }
    } catch {
        $p = Start-Process -FilePath $exe -ArgumentList "serve","--origin",$origin,"--auth","secret-url","--port",$port `
             -WorkingDirectory $workDir -RedirectStandardOutput $out -RedirectStandardError $err `
             -PassThru -WindowStyle Hidden
        Log "    进程 PID=$($p.Id)（Start-Process 兜底）"
    }
    # 让服务自己把输出写到 serve.log（启动器日志），便于出事后查
    Start-Sleep -Milliseconds 800

    $ready = $false
    for ($i = 1; $i -le 40; $i++) {
        Start-Sleep -Seconds 1
        if (Test-NetConnection -ComputerName 127.0.0.1 -Port $port -InformationLevel Quiet -WarningAction SilentlyContinue) {
            $ready = $true
            Log "    ✓ 端口就绪（第 $i 秒）"
            break
        }
    }
    if (-not $ready) {
        Log "    ✗ 40 秒内端口未就绪"
        exit 1
    }
}

# Check the local MCP handshake before exposing the listener.
$ErrorActionPreference = 'Stop'
$rt = Get-Content -LiteralPath (Join-Path $workDir 'runtime.json') -Encoding UTF8 -Raw | ConvertFrom-Json
if ($rt.origin -ne $origin -or $rt.port -ne $port -or $rt.authMode -ne 'secret-url' -or $rt.mcpPath -notmatch '^/mcp/[A-Za-z0-9_-]+$') {
    Log '运行配置不匹配，未挂载 Funnel'
    exit 1
}
$probe = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"1"}}}'
function Test-BridgeEndpoint([string]$Url, [bool]$Direct) {
    $client = New-Object System.Net.WebClient
    try {
        if ($Direct) { $client.Proxy = $null }
        $client.Headers['Content-Type'] = 'application/json'
        $client.Headers['Accept'] = 'application/json, text/event-stream'
        $reply = $client.UploadString($Url, 'POST', $probe) | ConvertFrom-Json
        return [bool]$reply.result.serverInfo
    } catch { return $false } finally { $client.Dispose() }
}
if (!(Test-BridgeEndpoint "http://127.0.0.1:$port$($rt.mcpPath)" $true)) {
    Log '本地 MCP 初始化失败，未挂载 Funnel'
    exit 1
}
$endpoint = $origin + $rt.mcpPath
foreach ($try in 1..3) {
    & $ts funnel --bg $port | Out-Null
    if ($LASTEXITCODE -eq 0 -and ((Test-BridgeEndpoint $endpoint $true) -or (Test-BridgeEndpoint $endpoint $false))) {
        if ($env:GB_WRITE_DESKTOP -eq '1') {
            Set-Content -LiteralPath $deskFile -Value $endpoint -Encoding UTF8
        }
        Log '公网 MCP 初始化成功'
        exit 0
    }
    Start-Sleep -Seconds 5
}
Log '公网 MCP 自检失败，请检查 Funnel 和网络'
exit 1
