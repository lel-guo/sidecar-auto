# SidecarAuto

[![macOS](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](https://github.com/lel-guo/sidecar-auto)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-orange?logo=swift)](https://github.com/lel-guo/sidecar-auto)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[English](README.md) | 简体中文

**轻量、零依赖的 macOS 随航（Sidecar）自动连接工具——插线即连、静默无打扰、不抢屏幕。**

把 iPad 插上 Mac 即可自动扩展为副屏，无需每次手动点菜单；设备未就绪时安静等待不弹报错框，手动断开充电时也不会反复重连打扰你。

---

## 核心特性

- **有线即插即用（默认 `wired` 模式）**：插上 USB 线自动通过高带宽 USB Direct 启用随航；拔线自动清理连接。
- **三种连接模式**：支持 `wired`（仅限有线，默认）、`auto`（有线优先 + 无线兜底）、`wireless`（无线随航）。
- **多台 iPad 无缝支持**：家里有多台 iPad 时，插哪台自动连哪台；也支持在 `config.json` 中按优先级配置设备白名单。
- **静默不打扰**：连接前精确校验具体设备的随航在线/有线状态，每次状态变化最多尝试 1 次（绝不循环重试弹窗）；还可选开启辅助功能兜底，自动点掉偶发的系统随航报错框。
- **尊重手动断开**：插着线只想充电、手动断开了随航？程序会保持静默，直到下次重新拔插 USB。
- **息屏/唤醒自动恢复**：锁屏或休眠前处于连接状态时，解锁/唤醒后自动恢复随航。
- **纯原生、零外部依赖**：纯 Swift 编写，不依赖第三方二进制工具；以后台 `LaunchAgent` 静默运行（无 Dock 图标）。

---

## 环境要求

- **macOS 13 (Ventura) 及以上**（Apple Silicon 与 Intel 均支持）
- **Swift 5.10+**（只需安装 Apple Command Line Tools：`xcode-select --install`，无需完整 Xcode）
- 支持随航的 Mac 与 iPad，且登录同一 Apple ID

---

## 快速开始

```bash
git clone https://github.com/lel-guo/sidecar-auto.git
cd sidecar-auto

# 编译打包并安装为后台自启服务（默认 wired 有线模式）
./scripts/install.sh
```

安装时也可直接指定模式：

```bash
./scripts/install.sh --mode auto       # 有线优先，无线兜底
./scripts/install.sh --mode wireless   # 纯无线模式
```

### 查看当前识别到的 iPad 与连接方式

```bash
~/.local/share/sidecar-auto/SidecarAuto.app/Contents/MacOS/SidecarAuto devices
```

输出示例：

```text
iPad Pro	[iPad14,5]	(wired,wireless,connected)	status=0x8001880306	id=...
iPad mini	[iPad14,1]	(wireless)	status=0x880302	id=...
```

---

## 三种模式说明

| 模式 | 何时自动连接 | 多台 iPad 优先级 | 拔掉 USB 线后 | 锁屏 / 唤醒恢复 |
|---|---|---|---|---|
| **`wired`**（默认） | 仅当某台 iPad 实际插着 USB 线时 | 插哪台连哪台（或按 `devices` 白名单顺序） | 自动断开（`disconnectOnUnplug: true`） | 仅恢复锁屏前原本已连的设备 1 次 |
| **`auto`** | 有线 iPad 优先；无插线设备时回退到无线可达 iPad | 有线 > 无线 > `devices` 白名单顺序 | 不断开，允许继续走无线；无线失败后插线会触发 1 次有线尝试 | 仅恢复锁屏前原本已连的设备 1 次 |
| **`wireless`** | 任意符合条件的无线可达 iPad | `devices` 白名单顺序 > 先就绪优先 | 无影响 | 仅恢复锁屏前原本已连的设备 1 次 |

---

## 配置文件

默认配置文件路径：`~/Library/Application Support/SidecarAuto/config.json`

生成默认配置：

```bash
~/.local/share/sidecar-auto/SidecarAuto.app/Contents/MacOS/SidecarAuto init-config
```

| 配置项 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `mode` | `"wired" \| "auto" \| "wireless"` | `"wired"` | 连接模式 |
| `devices` | `[String]` | `[]` | 可选的 iPad 名称白名单（按优先级排序；留空表示允许全部 iPad） |
| `plugSettleSeconds` | `Number` | `3` | 检测到插线后的等待稳定秒数 |
| `wakeSettleSeconds` | `Number` | `6` | 唤醒/解锁后恢复连接前的等待秒数 |
| `disconnectOnUnplug` | `Bool` | `true` | `wired` 模式下拔线是否自动断开随航 |
| `disconnectOnLock` | `Bool` | `false` | 锁屏时是否主动断开随航 |
| `strictWiredTransport` | `Bool` | `false` | 实验性选项：强制锁定有线通道（建议保持 `false`，插线时 macOS 原生即走 USB Direct 且休眠唤醒更稳定） |
| `operationTimeoutSeconds` | `Number` | `30` | 单次连接/断开子进程的超时秒数 |
| `alertDismissWindowSeconds` | `Number` | `15` | 发起连接后自动监控并关闭随航报错框的窗口秒数（设 `0` 关闭） |

---

## 常用 CLI 命令

```bash
SidecarAuto devices                  # 列出所有随航设备及实时 wired/wireless 状态
SidecarAuto status                   # 查看守护进程与设备状态 JSON
SidecarAuto pause                    # 暂停自动连接
SidecarAuto resume                   # 恢复自动连接
SidecarAuto connect "My iPad"        # 手动连接一次
SidecarAuto disconnect "My iPad"     # 手动断开
SidecarAuto init-config              # 生成默认 config.json
SidecarAuto request-ax               # 触发辅助功能权限请求（可选）
```

---

## 可选：自动关闭偶发系统报错弹窗

如果 iPad 插着线但恰好处于锁屏或暂不可达状态，macOS 系统（`SidecarDisplayAgent`）可能会弹出「无法连接」提示框。若希望在发起连接后的 15 秒窗口内自动静默点掉随航报错框，可执行：

```bash
open -n "$HOME/.local/share/sidecar-auto/SidecarAuto.app" --args request-ax
```

然后在 **系统设置 → 隐私与安全性 → 辅助功能** 中开启 **SidecarAuto**。  
该逻辑仅在发起连接后的短窗口内运行，空闲时零轮询，且严格校验弹窗文本，不会误关其他系统提示。

---

## 本地开发与测试

```bash
# 运行纯状态机与弹窗匹配单元测试（无需完整 Xcode）
swift run SidecarCoreKitTests

# 编译 Release 版本
swift build -c release --product sidecar-auto
```

### 目录结构

```text
Sources/
├── SidecarCoreKit/
│   ├── Models.swift           # 模式、配置、设备快照与生命周期状态
│   ├── PolicyEngine.swift     # 纯确定性状态机（无 I/O，100% 可单测）
│   ├── AlertMatcher.swift     # 中英文随航报错框精准匹配器
│   ├── SidecarBridge.swift    # macOS SidecarCore.framework 动态封装
│   ├── AlertDismisser.swift   # 连接窗口期辅助功能消弹器
│   └── SystemObservers.swift  # IOKit Apple USB 与锁屏/唤醒监听
└── sidecar-auto/
    ├── Daemon.swift           # 事件循环与带超时的自子进程隔离执行
    └── main.swift             # CLI 入口
Tests/
└── SidecarCoreKitTests/
    └── main.swift             # 覆盖三种模式与边界条件的单元测试
```

---

## 卸载

```bash
./scripts/uninstall.sh           # 移除自启服务与应用包（保留配置与日志）
./scripts/uninstall.sh --purge   # 彻底清理（含配置与日志）
```

---

## 说明与开源协议

`SidecarAuto` 动态调用 macOS 内置私有框架 `SidecarCore.framework` 进行设备发现与连接管理，未来 macOS 系统更新可能会导致私有接口变动。

本项目基于 [MIT License](LICENSE) 开源。
