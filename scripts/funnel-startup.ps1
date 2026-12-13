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
$port     = if ($env:GB_PORT) { [int]$env:GB_PORT } else { 18080 }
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

function Run([string]$label, [scriptblock]$block) {
    Log ">>> $label"
    try {
        $out = & $block 2>&1 | Out-String
        if ($out.Trim()) { Log "    output: $($out.Trim())" }
        return $out
    } catch {
        Log "    ERROR: $($_.Exception.Message)"
        return $null
    }
}

# 每次启动新段落
Add-Content -Path $logFile -Value ("`r`n========== 启动 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==========") -Encoding UTF8

# ---------- 1. 等 Tailscale 就绪（最多 180 秒）----------
Log "步骤1：等待 Tailscale 连接"
$ipOk = $false
for ($i = 1; $i -le 90; $i++) {
    $st = ""
    try {
        $job = Start-Job -ScriptBlock { param($p) & $p status 2>&1 | Out-String } -ArgumentList $ts
        if (Wait-Job $job -Timeout 5) { $st = Receive-Job $job }
        Remove-Job $job -Force -ErrorAction SilentlyContinue
    } catch { $st = "" }
    if (-not $st) { $st = "" }
    if ($st -match "(\d{1,3}\.){3}\d{1,3}\s+\S+\s+\S+@") {
        $ipOk = $true
        Log "    Tailscale 已就绪（第 $i 次检查，约 $($i*2) 秒）"
        break
    }
    if ($i % 15 -eq 0) { Log "    仍在等待... 已 $($i*2) 秒" }
    Start-Sleep -Seconds 2
}
if (-not $ipOk) {
    Log "    ✗ Tailscale 180 秒内未就绪，放弃"
    exit 1
}
Log "    status 输出："
Log ("    " + ((& $ts status 2>&1 | Out-String).Trim() -replace "`r?`n", "`r`n    "))

# ---------- 2. 挂载 Funnel（重试 3 次）----------
Log "步骤2：挂载 Funnel 到 127.0.0.1:$port"
$funnelOk = $false
for ($try = 1; $try -le 3; $try++) {
    $r = Run "funnel --bg $port（第 $try 次）" { & $ts funnel --bg $port }
    Start-Sleep -Seconds 3
    $fs = & $ts funnel status 2>&1 | Out-String
    Log "    funnel status："
    Log ("    " + ($fs.Trim() -replace "`r?`n", "`r`n    "))
    if ($fs -match "proxy http://127\.0\.0\.1:$port") {
        $funnelOk = $true
        Log "    ✓ Funnel 挂载成功"
        break
    }
    Log "    ✗ 第 $try 次未生效，5 秒后重试"
    Start-Sleep -Seconds 5
}
if (-not $funnelOk) { Log "    ✗ Funnel 三次均失败，继续尝试启动服务" }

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
    $cmdline = '"' + $exe + '" serve --origin ' + $origin + ' --auth secret-url'
    try {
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
        $p = Start-Process -FilePath $exe -ArgumentList "serve","--origin",$origin,"--auth","secret-url" `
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
        if (Test-Path $err) { Log ("    stderr: " + ((Get-Content $err -ErrorAction SilentlyContinue | Select-Object -Last 10) -join " / ")) }
    }
}

# ---------- 4. 抓 endpoint 写桌面 ----------
Log "步骤4：抓取 MCP endpoint"
$endpoint = $null
$latestOut = Get-ChildItem $logDir -Filter "serve-*.out" -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($latestOut) {
    $line = Get-Content $latestOut.FullName -ErrorAction SilentlyContinue | Where-Object { $_ -match "MCP endpoint:" } | Select-Object -First 1
    if ($line) { $endpoint = ($line -split "MCP endpoint:",2)[1].Trim() }
}
# WMI 分离启动时 stdout 不落盘，直接用 runtime.json
if (-not $endpoint) {
    # 从 runtime.json 兜底
    try {
        $rt = Get-Content (Join-Path $workDir "runtime.json") -Raw | ConvertFrom-Json
        $endpoint = $rt.origin + $rt.mcpPath
        Log "    从 runtime.json 兜底取得"
    } catch { Log "    ✗ 无法取得 endpoint" }
}
if ($endpoint) {
    Log "    endpoint = $endpoint"
    $body = @"
Gemini Bridge MCP 地址（Tailscale Funnel · 固定地址，重启不变）
更新时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

$endpoint

粘贴到 Gemini -> 关联应用 -> + 自定义
（地址含密钥，等同密码，请勿外传）
"@
    $body | Set-Content -Path $deskFile -Encoding UTF8
    Log "    ✓ 已写入桌面：$deskFile"
}

# ---------- 5. 最终自检 ----------
Log "步骤5：最终自检"
if ($endpoint) {
    $tmp = Join-Path $env:TEMP "gb_probe.json"
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"1"}}}' |
        Set-Content -Path $tmp -Encoding UTF8 -NoNewline
    $code = & curl.exe -sS --ssl-no-revoke -o NUL -w "%{http_code}" -X POST $endpoint `
            -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" `
            --data-binary "@$tmp" --max-time 30 2>&1
    Log "    公网自检 HTTP $code"
    if ("$code" -eq "200") { Log "    ✓✓ 全部就绪" } else { Log "    ✗ 公网自检未通过" }
} else {
    Log "    ✗ 无 endpoint，跳过自检"
}

Log "========== 结束 =========="

