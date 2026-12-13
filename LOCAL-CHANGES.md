# 完整包说明（上游 0.1.9 + 本机全部改动）

这个包就是**当前这台机器上跑的完整 bridge**，不是补丁，解压就能用：

```
backend/         Python 服务端（含本机改过的 7 个文件 + 新增 gb_vision.py）
extension/       浏览器扩展源码
plugins/         godot / web 插件
skills/          gemini-bridge-local-code
scripts/         安装脚本 + 三个开机自启脚本（已改成环境变量版）
vision/          OCR 与图像预处理脚本（不含 3.2 GB 模型）
python_extras/   包外的 gb_review.py / gb_cache.py
docs/            PROTOCOL.md
```

上游源码逐字节来自 `Gemini-Bridge-0.1.9/src.zip`，下面只列**本机改过的那 7 个文件**。

## 一、backed 内的改动（已覆盖上游同名文件）

| 文件 | 改动时间 | 改了什么 |
| --- | --- | --- |
| `backend/gemini_bridge/service.py` | 2026-12-13 15:43 | 工具清单与 instructions 收敛；新增 `GB-Selective-1` 选择性读图指引；`initialize` 返回体重写 |
| `backend/gemini_bridge/files.py` | 2026-12-13 15:41 | `file_access_scope` 返回键挂 `review_guidance`；读图默认走 OCR，`visual=true` 才进模型 |
| `backend/gemini_bridge/command_runtime.py` | 2026-12-13 15:41 | 命令执行链路调整（checkpoint / 输出截断） |
| `backend/gemini_bridge/gb_vision.py` | 2026-12-13 00:57 | **新增**。本地视觉：Windows OCR + Qwen3-VL-4B（llama.cpp mtmd），带 sha256、尺寸与交叉校验提示 |
| `backend/gemini_bridge/permission_engine.py` | 2026-12-12 22:20 | 权限判定调整（`check_chat_ticket` 早放行） |
| `backend/gemini_bridge/control_store.py` | 2026-12-12 22:19 | `chat_ticket()` / `session.ticket_mismatch` 逻辑调整 |
| `backend/gemini_bridge/window_screenshot.py` | 2026-12-13 00:57 | 窗口截图：标题唯一性校验与错误提示 |

## 二、新增目录

| 路径 | 内容 |
| --- | --- |
| `vision/ocr.ps1` | Windows.Media.Ocr 调用脚本（PowerShell，经 `GB_VISION_IMAGE` 传图） |
| `vision/enhance.py` | 图像预处理（缩放、白底合成、去透明通道） |
| `vision/check.py` | 视觉链路自检 |
| `scripts/funnel-startup.ps1` | **开机自启（主用）**：拉 Tailscale Funnel + 起 gemini-bridge serve，每步写日志 |
| `scripts/autostart-tunnel.ps1` | 开机自启的早期版本，逻辑同上、无逐步骤日志，留作参考 |
| `scripts/native-host.cmd` | 浏览器 Native Messaging 宿主，安装脚本会按当前用户重写 |
| `python_extras/gb_review.py` | 复核提示词拼装（未装进包，独立文件） |
| `python_extras/gb_cache.py` | 视觉结果缓存（未装进包，独立文件） |

## 三、自启动配置

Windows 侧只注册了一个**登录触发器**计划任务，不写注册表 Run 键：

```
任务名  GeminiBridge Funnel Startup
触发器  MSFT_TaskLogonTrigger（用户登录时）
动作    powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<状态目录>\funnel-startup.ps1"
```

`scripts/funnel-startup.ps1` 里所有机器相关的值都改成了可覆盖的环境变量，
没有硬编码用户名、路径和 tailnet 域名：

| 环境变量 | 缺省值 | 说明 |
| --- | --- | --- |
| `TS_EXE` | `C:\Program Files\Tailscale\tailscale.exe` | tailscale 可执行文件 |
| `GB_EXE` | `%LOCALAPPDATA%\GeminiBridge\install\bin\gemini-bridge.exe` | 桥接启动器 |
| `GB_STATE_DIR` | `%LOCALAPPDATA%\GeminiBridge` | 状态目录（sqlite / logs / runtime.json） |
| `TS_ORIGIN` | 空 | Funnel 域名，如 `https://xxx.yyy.ts.net`，**必须自己填** |
| `GB_PORT` | `18080` | 本地监听端口，**按自己需要改** |

注册计划任务（管理员 PowerShell）：

```powershell
$action  = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PWD\scripts\funnel-startup.ps1`""
$trigger = New-ScheduledTaskTrigger -AtLogOn
Register-ScheduledTask -TaskName "GeminiBridge Funnel Startup" -Action $action -Trigger $trigger -Force
```

## 四、不进仓库的东西

| 文件 | 原因 |
| --- | --- |
| `runtime.json` | 运行期生成，含端口、origin、nonce、mcpPath |
| `secret_url.json` | 含 MCP 访问令牌 |
| `owner.sqlite3` / `control.sqlite3` | 含会话、审批历史、聊天凭证 |
| `projects.json` / `chromium-host.json` | 含本机路径与扩展 ID |
| `vision/*.gguf` | 模型权重，约 3.2 GB，需自行下载 |
| `vision/engine/*` | llama.cpp Windows 预编译二进制，约 80 MB，需自行下载 |
| `logs/` | 运行日志 |
| `backup-*` / `patches-*` | 历史备份 |

## 五、视觉模型怎么摆回去

```
vision/
├── Qwen3-VL-4B-Instruct-Q4_K_M.gguf    约 2.4 GB
├── mmproj-F16.gguf                      约 0.8 GB
├── engine/llama-mtmd-cli.exe            来自 llama.cpp Windows release
├── ocr.ps1
└── enhance.py / check.py
```

`gb_vision.py` 按 `%LOCALAPPDATA%\GeminiBridge\vision` 找模型与引擎，
找不到时 `describe()` 抛 `FileNotFoundError`，`evidence` 里会记 `qwen3_vl_4b_status`。

## 六、已知问题

- `vision/ocr.ps1` 常见返回空字符串：WinRT 的 `OcrResult.Text` 在某些系统上不拼接行，
  或 `TryCreateFromUserProfileLanguages()` 返回 null。目前空返回被判成 `no_text` 而不是失败，
  所以上游看到 `ok` 不代表数字读到了。
- `gb_vision.py` 的数字交叉校验（`crosscheck`）只在 OCR 出了 4 位以上数字时才触发，
  OCR 为空时该检查等于不存在。
