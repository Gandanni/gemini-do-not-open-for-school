# Gemini Bridge 0.2.7-local · 定制版升级指南

本版将 [上游 v0.2.7](https://github.com/Sword-New-New/Gemini-Bridge/releases/tag/v0.2.7) 合入 0.1.10-local，保留本地审批、任务续查、按需视觉分析和批量文档检查。下载 [完整安装包](https://github.com/Gandanni/gemini-do-not-open-for-school/releases/latest/download/gemini-bridge-local.zip)，解压到固定目录。安装脚本需要联网下载 Python 依赖。浏览器扩展已构建，源码用户才需要自行运行 Node。

## 0.2.7-local 升级要点

- 同步更新助手和浏览器扩展。支持按对话切换项目、嵌套目录、Agent 模式及 Windows 桌面控件。保留现有项目授权，整盘权限无需开启。上游默认加载项目指令，在不受信任的项目可设置 `auto_instructions: false`。
- 前台命令最多等待 20 秒，有限任务可用原 job_id 等待最多 35 秒。重启后的历史快照只含状态，无日志。unknown 需要核对产物。平台工具调用限额仍然有效。
- 已有 Tailscale 自启动时保留原脚本、端口和私密地址，只运行一个服务。无需再启动 app 或 tunnel。切勿把私密链接发到公开渠道。
- 旧版无 key 的 Chromium 扩展换成固定 ID 后需重新登记并核对配对。保持原目录及原清单的 key 策略可保留旧 ID。更新后在扩展管理页重新加载并刷新 Gemini。
- 源码用户先运行 `node extension/build.mjs`。下方安装命令只适用于定制版，原版 bootstrap 下载的是上游发行包。

## Windows 安装与升级

1. 安装 Python 3.11 或更新版本。保留当前项目和密钥备份，等待正在运行的任务完成，退出旧版服务。不要把备份放进共享工作区。
2. 在解压目录打开 PowerShell。将下面的路径改成你要使用的现有工作区。Chromium 系浏览器先加载包里的 `dist\chromium`，再把实际扩展 ID 填入命令。Firefox 的 ZIP 只用于临时加载，未做 Mozilla 签名。

```powershell
$workspace = Join-Path ([Environment]::GetFolderPath('Desktop')) 'task\gemini'
.\scripts\install.ps1 -Workspace $workspace -ChromeId '替换成扩展管理页面显示的32位ID'
```

3. Firefox 用户可省略 `-ChromeId`。需要独立审批窗口时增加 `-Desktop`。不传 `-Workspace` 就不复制网页工具。安装器不自动注册项目、不授予权限、不启用公网隧道。新用户按 [中文说明](README.zh-CN.md) 添加项目和连接。已有项目不要重复登记。
4. 重新启动服务并刷新扩展。在新终端运行 `gemini-bridge --version`，预期显示 `0.2.7`。从 Gemini 调用 `file_access_scope`，检查根目录和 Windows 版的 `GB-Net-1`。启用了聊天凭证的连接需使用当前聊天的有效凭证。缺失或无效时按提示点击「填入凭证」，不要将密钥贴进聊天。
5. 只更新辅助文件时使用 `scripts\install-local.ps1 -Workspace $workspace`。请先安装新版的 Python 依赖。内容有变化的辅助文件先备份至 `%LOCALAPPDATA%\GeminiBridge\backups\local-*`，备份不包含整个虚拟环境。回退时使用对应版本的安装包和备份。

## 网页和 GitHub 检索

双击工作区的「网页检索.cmd」，或在工作区运行以下命令。独立使用脚本可安装 `beautifulsoup4` 和 `certifi`。使用 Bridge 虚拟环境时无需再装这两项。

```powershell
$py = "$env:LOCALAPPDATA\GeminiBridge\install\venv\Scripts\python.exe"
& $py -B -X utf8 net.py https://example.com --report
& $py -B -X utf8 net.py Gandanni/gemini-do-not-open-for-school --report --extra 1 -k Bridge
```

报告存入脚本旁的「网页报告」。检查返回的 `ok`、`warnings` 和报告正文。关键词仅在已提取的内容内匹配。动态渲染、登录要求、请求超时和 GitHub 限流均可能影响结果。网页里的命令只作为引用。不要输入含密钥的网址。更多用法见 [网页检索说明](tools/web/网页检索说明.md)。

## 本地分析组件

| 功能 | 需要准备的内容 |
| --- | --- |
| 基础 OCR | Windows 对应语言的 OCR 组件。以识别文本和状态判断，不把空字符串当成成功。 |
| 可选增强 | `vision/enhance.py` 使用 Pillow。额外的中文识别依赖本机 CnOCR、ONNX Runtime 及其模型，缺失时保留 Windows OCR。可用 `GB_OCR_PYTHON` 指定解释器。 |
| Qwen | 在 `%LOCALAPPDATA%\GeminiBridge\vision` 放置 `Qwen3-VL-4B-Instruct-Q4_K_M.gguf`。文本摘要需要 `engine\llama-completion.exe`，视觉分析另需 `mmproj-F16.gguf` 和 `engine\llama-mtmd-cli.exe` 及对应动态库。权重和引擎不随包分发。 |
| Word 与 CAD | 需要安装对应 Windows 桌面软件。Word 批量检查依赖 PyMuPDF、Pillow、pywin32。使用 `gb_review.py word-batch` 或 `gb_review.py cad`，将文件路径作为下一参数。 |

默认 OCR 只读取文字，`read_image(visual=true)` 才请求视觉模型。网页 `--ai` 只概括正文前 2100 个字符。模型输出需要核对。

## 连接和更新

- 扩展在本仓库查询新版本。修改扩展目录可能改变未打包扩展的 ID，换目录后请重新登记实际 ID。
- 新的登录脚本位于 `%LOCALAPPDATA%\GeminiBridge\templates\funnel-startup.ps1`，不会覆盖已启用的登录脚本。按 [Tailscale 配置](README.zh-CN.md) 手动切换。模板先验证本地 MCP 再挂载 Funnel，默认端口 47645。默认不把私密地址写入日志或桌面。请勿将包含密钥的文件放入公开仓库。
- 本包不携带项目授权、用户工作区、数据库、聊天记录、密钥、任务历史或本机模型。不要把项目目录直接指向系统盘或用户主目录。
