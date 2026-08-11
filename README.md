# Pi Agent + 微信 + Codex（Windows / macOS）

[![CI](https://github.com/Iranb/pi-agent-wechat-codex-windows/actions/workflows/ci.yml/badge.svg)](https://github.com/Iranb/pi-agent-wechat-codex-windows/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Iranb/pi-agent-wechat-codex-windows)](https://github.com/Iranb/pi-agent-wechat-codex-windows/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

这是一套本地部署方案：微信消息由 `pi-wechat-assistant` 交给 Pi，Pi 使用本地 OpenAI 兼容网关进行推理，并可通过 `codex_delegate` 插件调用当前电脑上已经登录的 Codex CLI 完成代码分析或文件修改。

Windows 和 macOS 使用同一套 Pi 工作区、微信插件和 Codex 委托插件，但后台运行方式不同：

| 平台 | Pi 后台方式 | Codex 调用方式 | 密钥存储 |
| --- | --- | --- | --- |
| Windows | LocalSystem Windows 服务 | 隐藏托盘 Broker + ACL 命名管道 | DPAPI + 文件 ACL |
| macOS | 当前用户 LaunchAgent | Pi 直接启动 `codex exec` | 登录 Keychain |

## 目录

- [系统结构](#系统结构)
- [开始前必须确认](#开始前必须确认)
- [网关、模型和代理配置](#网关模型和代理配置)
- [Windows 安装](#windows-安装)
- [macOS 安装](#macos-安装)
- [连接微信](#连接微信)
- [通过微信调用 Codex](#通过微信调用-codex)
- [服务管理与测试](#服务管理与测试)
- [修改现有配置](#修改现有配置)
- [常见故障](#常见故障)
- [安全边界](#安全边界)
- [版本、校验和与许可证](#版本校验和与许可证)

## 系统结构

### Windows

```text
微信
  -> pi-wechat-assistant
  -> Pi RPC（Windows 服务 / LocalSystem）
  -> codex_delegate
  -> ACL 保护的本地命名管道
  -> 当前登录用户的隐藏托盘 Broker
  -> Codex CLI（read-only / workspace-write）
  -> F:\PiAgent\workspace
```

Windows 服务账户没有交互式登录令牌，不能直接使用 Codex 的 Windows `unelevated` 沙箱，因此 Codex 在当前用户会话中的隐藏托盘进程里运行。中文任务通过原始 UTF-8 字节传输，避免 Windows 旧代码页造成乱码。

### macOS

```text
微信
  -> pi-wechat-assistant
  -> Pi RPC Supervisor（当前用户 LaunchAgent）
  -> codex_delegate
  -> Codex CLI（macOS 原生沙箱）
  -> ~/Library/Application Support/PiAgent/workspace
```

macOS 下 Pi 和 Codex 都以当前登录用户运行，因此不需要 Windows Broker。Codex CLI 官方支持 macOS，沙箱使用系统内置 Seatbelt。参见 [Codex CLI](https://learn.chatgpt.com/docs/codex/cli) 和 [Codex Sandbox](https://learn.chatgpt.com/docs/sandboxing)。

## 开始前必须确认

### 通用要求

- Git
- Node.js `22.19.0` 或更新版本
- npm
- Codex CLI 已安装并完成登录
- OpenAI 兼容网关已启动
- 网关 token 能访问所选模型
- 微信账号可以完成二维码登录

先检查 Codex：

```text
codex --version
codex login status
```

macOS/Linux 可以按照官方方式安装 Codex CLI：

```bash
curl -fsSL https://chatgpt.com/codex/install.sh | sh
codex login
```

Windows 请按照 [Codex CLI 官方文档](https://learn.chatgpt.com/docs/codex/cli)安装并登录。

### 获取稳定版本

推荐从 [GitHub Releases](https://github.com/Iranb/pi-agent-wechat-codex-windows/releases/latest)
下载最新的 `.zip` 或 `.tar.gz`，并按照同一 Release 中的 `SHA256SUMS.txt`
验证文件完整性。也可以直接克隆 `main`：

```bash
git clone https://github.com/Iranb/pi-agent-wechat-codex-windows.git
cd pi-agent-wechat-codex-windows
```

## 网关、模型和代理配置

默认值如下：

| 配置 | 默认值 | 用途 |
| --- | --- | --- |
| Gateway Base URL | `http://localhost:63345/v1` | Pi 使用的 OpenAI 兼容 API |
| Default Model | `gpt-5.6-luna` | Pi 主模型 |
| HTTP / HTTPS Proxy | `http://127.0.0.1:18082` | Codex 和相关网络请求的 HTTP 代理 |
| SOCKS / ALL Proxy | `socks5://127.0.0.1:18080` | Codex 和 Cockpit 的 SOCKS 代理 |
| `NO_PROXY` | `localhost,127.0.0.1,::1` | 防止本地网关绕到代理 |

### 网关必须提供的接口

安装器会访问：

```text
GET  /v1/models
POST /v1/responses
```

`/v1/models` 返回格式至少需要包含：

```json
{
  "data": [
    { "id": "gpt-5.6-luna" }
  ]
}
```

安装器不会盲目写入模型。如果 `gpt-5.6-luna` 不在 `/models` 返回结果中，安装会停止并显示实际可用模型。此时应使用网关返回的精确模型 ID，而不是使用 `luna-max` 等推测名称。

### `localhost` 的含义

`localhost` 永远表示“运行 Pi 的这台电脑”。

- 网关和 Pi 在同一台电脑：使用默认 `http://localhost:63345/v1`。
- 网关在另一台 Windows 电脑：Mac 上必须使用 Windows 的局域网 IP，例如 `http://192.168.1.20:63345/v1`。
- 使用局域网地址时，还要确认网关监听的不是仅限 `127.0.0.1`，并允许防火墙入站访问 `63345`。

### 代理是否应该启用

- 本机确实有代理监听 `127.0.0.1:18082` 和 `127.0.0.1:18080`：保留默认值。
- Mac 上没有运行该代理：安装时把两个代理参数设置为空。
- 本地网关不应经过代理；安装器已经配置 `NO_PROXY`。
- `502 ... chatgpt.com/backend-api/codex/responses: EOF` 通常表示网关或 Cockpit 到上游的连接中断，需要检查 Cockpit 账号和代理，而不是修改 Pi 模型名称。

## Windows 安装

### 1. 准备

建议使用 Windows 11，并以管理员身份打开 PowerShell。默认安装位置是 `F:\PiAgent`；如果电脑没有 `F:` 盘，必须通过 `-InstallRoot` 指定其他位置。

```powershell
git clone https://github.com/Iranb/pi-agent-wechat-codex-windows.git
Set-Location .\pi-agent-wechat-codex-windows

codex login status
Set-ExecutionPolicy -Scope Process Bypass
```

### 2. 使用默认配置安装

```powershell
.\bootstrap.ps1
```

安装过程中会安全提示输入网关 token。不要把 token 写入 README、命令历史或 Git 文件。

### 3. 自定义安装

```powershell
.\bootstrap.ps1 `
  -InstallRoot 'F:\PiAgent' `
  -GatewayBaseUrl 'http://localhost:63345/v1' `
  -DefaultModel 'gpt-5.6-luna' `
  -HttpProxy 'http://127.0.0.1:18082' `
  -SocksProxy 'socks5://127.0.0.1:18080'
```

没有 `F:` 盘的示例：

```powershell
.\bootstrap.ps1 -InstallRoot 'D:\PiAgent'
```

安装器会执行以下操作：

1. 检查 Node、npm、Git、Codex 登录状态。
2. 安装 Pi 和 `pi-wechat-assistant`。
3. 从 `/models` 同步真实模型列表。
4. 使用 DPAPI 保存网关 token。
5. 创建并启动 `PiAgentWeChat` 服务。
6. 编译并注册隐藏托盘 Codex Broker。
7. 创建独立工作区和日志目录。

## macOS 安装

不要使用 `sudo`。LaunchAgent、Codex 登录、微信会话和登录 Keychain 都属于当前 macOS 用户。

### 1. 准备

```bash
git clone https://github.com/Iranb/pi-agent-wechat-codex-windows.git
cd pi-agent-wechat-codex-windows

chmod +x macos/*.sh macos/*.mjs
codex login status
```

### 2. 网关和代理都在这台 Mac 上

```bash
./macos/bootstrap.sh
```

默认数据目录：

```text
~/Library/Application Support/PiAgent
```

### 3. 网关位于另一台电脑

假设 Windows 网关地址为 `192.168.1.20:63345`，而 Mac 没有本地代理：

```bash
./macos/bootstrap.sh \
  --gateway 'http://192.168.1.20:63345/v1' \
  --model 'gpt-5.6-luna' \
  --http-proxy '' \
  --socks-proxy ''
```

### 4. 自定义所有参数

```bash
./macos/bootstrap.sh \
  --root "$HOME/Library/Application Support/PiAgent" \
  --gateway 'http://localhost:63345/v1' \
  --model 'gpt-5.6-luna' \
  --http-proxy 'http://127.0.0.1:18082' \
  --socks-proxy 'socks5://127.0.0.1:18080'
```

安装器会把网关 token 保存到登录 Keychain 的 `com.piagent.gateway` 项目中，只把非敏感配置写入：

```text
~/Library/Application Support/PiAgent/config/config.json
```

生成的 LaunchAgent：

```text
~/Library/LaunchAgents/com.piagent.wechat.plist
```

macOS 专用实现细节也可以查看 [macos/README.md](macos/README.md)。

## 连接微信

### Windows

安装完成后打开 Pi 控制台：

```powershell
& 'F:\PiAgent\scripts\open-pi-terminal.ps1'
```

如果安装在其他目录，请替换路径。然后在 Pi 中依次输入：

```text
/wechat login
/wechat start
/wechat autostart
```

扫描二维码并确认登录。配置完成后可以关闭终端；Windows 服务会继续在后台运行。

### macOS

初次二维码登录需要临时打开交互控制台：

```bash
"$HOME/Library/Application Support/PiAgent/bin/manage.sh" console
```

然后输入：

```text
/wechat login
/wechat start
/wechat autostart
```

完成后退出 Pi。`manage.sh` 会自动重新启动后台 LaunchAgent。

## 通过微信调用 Codex

Pi 默认只为 Codex 开放两种模式：

- `read-only`：分析、解释、代码审查，不修改文件。
- `workspace-write`：仅当消息明确要求实现、修复、创建或修改文件时使用。

只读示例：

```text
请调用本地 Codex，只读分析当前项目的启动流程，列出潜在问题，不要修改文件。
```

修改文件示例：

```text
请调用本地 Codex，在当前工作区创建 test-cn.txt，内容必须恰好为“中文编码测试成功”，完成后重新读取文件并确认。
```

代码任务示例：

```text
请让 Codex 检查当前仓库的测试失败原因，修复代码并运行相关测试。只允许修改当前工作区。
```

Pi 工作区之外的路径默认不属于授权范围。不要通过微信要求 Pi 或 Codex 读取 token、`.env`、SSH 密钥、浏览器资料或 Codex 登录文件。

## 服务管理与测试

### Windows

```powershell
$manage = 'F:\PiAgent\service\manage-pi-service.ps1'

& $manage -Action status
& $manage -Action start
& $manage -Action stop
& $manage -Action restart
& $manage -Action logs
& $manage -Action test-codex
& $manage -Action test-pi-codex
```

完整环境检查：

```powershell
& 'F:\PiAgent\scripts\check-environment.ps1'
```

`test-codex` 检查服务到 Codex；`test-pi-codex` 检查 Pi → 插件 → Codex，并验证中文 UTF-8 文件内容。

### macOS

```bash
PI_BIN="$HOME/Library/Application Support/PiAgent/bin"

"$PI_BIN/manage.sh" status
"$PI_BIN/manage.sh" start
"$PI_BIN/manage.sh" stop
"$PI_BIN/manage.sh" restart
"$PI_BIN/manage.sh" logs
"$PI_BIN/manage.sh" sync-models
"$PI_BIN/manage.sh" test-codex
"$PI_BIN/manage.sh" test-pi-codex
```

macOS LaunchAgent 在用户登录后启动，锁屏时继续运行，注销用户后停止。

## 修改现有配置

### 更换网关 token

Windows：

```powershell
& 'F:\PiAgent\scripts\set-local-codex-token.ps1'
& 'F:\PiAgent\service\install-pi-service.ps1'
```

第二条命令会把新 token 转换为服务可读取的机器级 DPAPI 数据并重新启动服务；需要管理员 PowerShell。

macOS：

```bash
"$HOME/Library/Application Support/PiAgent/bin/set-gateway-token.sh"
```

### 网关新增或删除模型

Windows：

```powershell
& 'F:\PiAgent\scripts\sync-local-codex-models.ps1'
Restart-Service PiAgentWeChat
```

macOS：

```bash
"$HOME/Library/Application Support/PiAgent/bin/manage.sh" sync-models
"$HOME/Library/Application Support/PiAgent/bin/manage.sh" restart
```

### 修改 URL、默认模型或代理

推荐使用新的参数重新运行对应平台的 `bootstrap`。安装器会重新生成服务配置，同时保留工作区和微信运行数据。

Windows 示例：

```powershell
.\bootstrap.ps1 `
  -InstallRoot 'F:\PiAgent' `
  -GatewayBaseUrl 'http://localhost:63345/v1' `
  -DefaultModel 'gpt-5.6-luna' `
  -HttpProxy 'http://127.0.0.1:18082' `
  -SocksProxy 'socks5://127.0.0.1:18080'
```

macOS 示例：

```bash
./macos/bootstrap.sh \
  --gateway 'http://localhost:63345/v1' \
  --model 'gpt-5.6-luna' \
  --http-proxy 'http://127.0.0.1:18082' \
  --socks-proxy 'socks5://127.0.0.1:18080'
```

## 常见故障

### `model_not_available`

```text
模型 xxx 不在当前 API Key 的可用模型范围内
```

原因：配置的模型 ID 不在当前 token 的 `/models` 返回列表中。

处理：

1. 确认使用了正确 token。
2. 重新运行模型同步。
3. 使用 `/models` 返回的精确 ID。
4. 如果要改变默认模型，使用新的 `-DefaultModel` 或 `--model` 重新运行安装器。

### `connection error`

依次检查：

1. 网关进程是否正在监听 `63345`。
2. Base URL 是否带 `/v1`。
3. token 是否正确。
4. Pi 和网关不在同一台机器时，是否错误使用了 `localhost`。
5. 本地请求是否错误进入代理。
6. 查看平台日志和 `/models` 同步结果。

### `502 upstream_error ... EOF`

Pi 已经连接到兼容网关，但网关连接 ChatGPT/Codex 上游失败。检查：

- Cockpit 账号是否有效。
- Cockpit 配置是否已重载。
- `127.0.0.1:18082` 和 `127.0.0.1:18080` 是否真的在当前机器监听。
- 全局 VPN 和 Clash/Cockpit 代理是否发生重复转发。
- 网关日志中是否存在认证刷新或上游超时。

Windows 使用 Cockpit 且确认代理端口正确时，可以重新写入 Cockpit 代理设置：

```powershell
& 'F:\PiAgent\scripts\set-cockpit-proxy.ps1'
```

### 微信提示只读文件系统

分析任务会默认使用 `read-only`。需要改文件时，消息中必须明确写出“创建、修改、修复或实现”，让 Pi 使用 `codex_delegate` 的 `workspace-write` 模式。仍有问题时运行完整 `test-pi-codex`。

### 中文乱码

当前插件使用 UTF-8 stdin 调用 Codex。运行对应平台的 `test-codex` 和 `test-pi-codex`；如果英文正常而中文失败，请附带这两个测试的日志。

### macOS LaunchAgent 没有运行

```bash
PI_BIN="$HOME/Library/Application Support/PiAgent/bin"
"$PI_BIN/manage.sh" status
"$PI_BIN/manage.sh" logs
"$PI_BIN/manage.sh" restart
```

确认安装器没有使用 `sudo`，并确认当前用户保持登录。

### Windows 服务没有运行

以管理员身份执行：

```powershell
& 'F:\PiAgent\service\manage-pi-service.ps1' -Action status
& 'F:\PiAgent\service\manage-pi-service.ps1' -Action logs
& 'F:\PiAgent\service\manage-pi-service.ps1' -Action restart
```

## 安全边界

- 仓库不保存网关 token、Codex 登录缓存、微信会话、Pi 会话或运行日志。
- Codex 委托插件不提供 `danger-full-access`。
- 默认分析模式为 `read-only`。
- 文件修改限制在 Pi 当前工作区。
- Windows 命名管道只允许当前用户、Administrators 和 LocalSystem。
- Windows token 使用 DPAPI 和 ACL 保护。
- macOS token 使用当前用户登录 Keychain。
- 不要把 macOS LaunchAgent 改成 root LaunchDaemon，除非另外设计安全的用户会话 Broker。

更多安全说明见 [SECURITY.md](SECURITY.md)。

## 版本、校验和与许可证

- 发布历史记录在 [CHANGELOG.md](CHANGELOG.md)。
- 每个 `vX.Y.Z` 标签会由 GitHub Actions 自动生成 `.zip`、`.tar.gz` 和
  `SHA256SUMS.txt`，并附加到对应的 GitHub Release。
- Windows 可以使用 `Get-FileHash <文件> -Algorithm SHA256` 验证下载文件。
- macOS 可以使用 `shasum -a 256 <文件>` 验证下载文件。
- 本项目采用 [MIT License](LICENSE)。

## 卸载

Windows：

```powershell
& 'F:\PiAgent\service\uninstall-pi-service.ps1'
```

macOS：

```bash
"$HOME/Library/Application Support/PiAgent/bin/uninstall.sh"
```

默认卸载只移除后台服务，保留工作区、配置、微信会话和凭据，防止误删用户数据。
