# Changelog

本项目的公开版本变更记录在此文件中。版本号遵循
[Semantic Versioning](https://semver.org/)。

## [Unreleased]

## [0.1.0] - 2026-08-11

首个公开版本：

- 支持 Windows 后台服务、隐藏托盘 Codex Broker 和微信接入。
- 支持 macOS LaunchAgent、Keychain 凭据存储和原生 Codex 沙箱。
- 支持从 OpenAI 兼容网关同步可用模型。
- 提供 Pi `codex_delegate` 插件，区分 `read-only` 和 `workspace-write`。
- 提供 Windows/macOS 安装、管理、自检和卸载脚本。
- 修复 Windows 中文任务在 Pi 到 Codex 委派过程中的 UTF-8 编码问题。

[Unreleased]: https://github.com/Iranb/pi-agent-wechat-codex-windows/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Iranb/pi-agent-wechat-codex-windows/releases/tag/v0.1.0
