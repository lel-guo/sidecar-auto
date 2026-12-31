# SidecarAuto

[![macOS](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](https://github.com/lel-guo/sidecar-auto)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-orange?logo=swift)](https://github.com/lel-guo/sidecar-auto)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

English | [简体中文](README.zh-CN.md)

**A lightweight, zero-dependency macOS background utility that automatically connects your iPad as a Sidecar display — quietly and reliably.**

Plug in your iPad and start working immediately. No manual menu clicks, no nagging error popups when an iPad isn't ready, and no fighting you when you disconnect.

---

## Features

- **Plug & Play (Wired Mode)** — Plug in an iPad over USB and Sidecar connects automatically via high-bandwidth USB Direct; unplug the cable and the session cleans up automatically.
- **Flexible Connection Modes** — Choose between `wired` (USB only, default), `auto` (USB preferred with wireless fallback), or `wireless` (Wi-Fi Sidecar).
- **Multi-iPad Support** — Own more than one iPad? Connects whichever iPad you plug in, or follows an optional ordered allowlist in `config.json`.
- **Quiet by Design** — Verifies each device's live Sidecar reachability before connecting, attempts only once per state change (no retry loops), and optionally dismisses rare macOS connection alerts via Accessibility.
- **Respects Manual Disconnect** — If you manually turn off Sidecar while keeping your iPad plugged in to charge, `SidecarAuto` stays out of your way until you replug.
- **Wake & Unlock Recovery** — Automatically restores a previously active Sidecar session after your Mac wakes or unlocks.
- **Native & Self-Contained** — Pure Swift with zero external binaries or third-party dependencies. Runs silently as a LaunchAgent (`LSUIElement`, no Dock icon).

---

## Requirements

- **macOS 13 (Ventura) or later** (Apple Silicon & Intel)
- **Swift 5.10+** (Apple Command Line Tools `xcode-select --install` is sufficient; full Xcode is not required)
- Sidecar-compatible Mac and iPad signed into the same Apple ID

---

## Quick Start

```bash
git clone https://github.com/lel-guo/sidecar-auto.git
cd sidecar-auto

# Build & install as a background LaunchAgent (default: wired mode)
./scripts/install.sh
```

Want a different mode on install?

```bash
./scripts/install.sh --mode auto       # Prefer USB, fall back to Wi-Fi
./scripts/install.sh --mode wireless   # Wi-Fi Sidecar
```

### Verify Live Devices

```bash
~/.local/share/sidecar-auto/SidecarAuto.app/Contents/MacOS/SidecarAuto devices
```

Example output:

```text
iPad Pro	[iPad14,5]	(wired,wireless,connected)	status=0x8001880306	id=...
iPad mini	[iPad14,1]	(wireless)	status=0x880302	id=...
```

---

## Connection Modes

| Mode | When It Connects | Multi-iPad Behavior | On Cable Unplug | On Lock / Wake |
|---|---|---|---|---|
| **`wired`** *(default)* | Only when a specific iPad is connected over USB | Connects whichever iPad is plugged in (or follows `devices` order) | Cleanly disconnects (`disconnectOnUnplug: true`) | Restores once if it was active before locking |
| **`auto`** | USB-cabled iPad first; falls back to wireless if none is cabled | Wired > Wireless > `devices` order | Keeps session running over Wi-Fi; plugging USB after a wireless failure triggers one fresh attempt | Restores once if it was active before locking |
| **`wireless`** | Any eligible wireless-reachable iPad | Follows `devices` order, then earliest reachable | N/A | Restores once if it was active before locking |

---

## Configuration

Default config path: `~/Library/Application Support/SidecarAuto/config.json`

Generate a default config file:

```bash
~/.local/share/sidecar-auto/SidecarAuto.app/Contents/MacOS/SidecarAuto init-config
```

| Option | Type | Default | Description |
|---|---|---|---|
| `mode` | `"wired" \| "auto" \| "wireless"` | `"wired"` | Connection policy mode |
| `devices` | `[String]` | `[]` | Optional ordered allowlist of iPad names (empty = allow any iPad) |
| `plugSettleSeconds` | `Number` | `3` | Wait time after USB plug-in before connecting |
| `wakeSettleSeconds` | `Number` | `6` | Wait time after Mac wake/unlock before recovering a session |
| `disconnectOnUnplug` | `Bool` | `true` | In `wired` mode, disconnect when the USB cable is removed |
| `disconnectOnLock` | `Bool` | `false` | Disconnect automatically when the Mac screen locks |
| `strictWiredTransport` | `Bool` | `false` | Experimental: lock transport to USB only (keep `false` for best sleep/wake stability; macOS natively uses USB Direct when cabled) |
| `operationTimeoutSeconds` | `Number` | `30` | Hard timeout for a single connect/disconnect call |
| `alertDismissWindowSeconds` | `Number` | `15` | Post-connect window for optional Accessibility alert dismissal (`0` disables) |

---

## CLI Usage

```bash
SidecarAuto devices                  # List Sidecar-capable iPads and live wired/wireless flags
SidecarAuto status                   # Print current daemon state & device status JSON
SidecarAuto pause                    # Pause automatic connections
SidecarAuto resume                   # Resume automatic connections
SidecarAuto connect "My iPad"        # Connect once manually
SidecarAuto disconnect "My iPad"     # Disconnect manually
SidecarAuto init-config              # Write default config.json
SidecarAuto request-ax               # Request Accessibility permission (optional)
```

---

## Optional: Auto-Dismiss System Error Alerts

If an iPad is plugged in but temporarily locked or unreachable, macOS (`SidecarDisplayAgent`) may show a native *"Unable to Connect"* dialog. To let `SidecarAuto` silently dismiss Sidecar-only error alerts during the 15-second post-connect window:

```bash
open -n "$HOME/.local/share/sidecar-auto/SidecarAuto.app" --args request-ax
```

Then enable **SidecarAuto** under **System Settings → Privacy & Security → Accessibility**.  
Outside that 15-second window, no Accessibility polling occurs, and unrelated macOS alerts are never touched.

---

## Development & Testing

```bash
# Run the pure state-machine & alert-matcher test suite (no Xcode required)
swift run SidecarCoreKitTests

# Build release binary
swift build -c release --product sidecar-auto
```

### Project Layout

```text
Sources/
├── SidecarCoreKit/
│   ├── Models.swift           # Connection modes, config, device snapshot, lifecycle states
│   ├── PolicyEngine.swift     # Pure, deterministic state machine (zero I/O)
│   ├── AlertMatcher.swift     # Localized (EN/ZH) Sidecar alert matcher
│   ├── SidecarBridge.swift    # Dynamic wrapper over macOS SidecarCore.framework
│   ├── AlertDismisser.swift   # Scoped post-connect Accessibility alert handler
│   └── SystemObservers.swift  # IOKit Apple USB + session lock/wake observers
└── sidecar-auto/
    ├── Daemon.swift           # Event loop & timed self-subprocess isolation
    └── main.swift             # CLI entry point
Tests/
└── SidecarCoreKitTests/
    └── main.swift             # Unit tests for wired/auto/wireless modes & edge cases
```

---

## Uninstall

```bash
./scripts/uninstall.sh           # Remove LaunchAgent and app bundle (keeps config/logs)
./scripts/uninstall.sh --purge   # Remove everything including config and logs
```

---

## Disclaimer & License

`SidecarAuto` dynamically interacts with Apple's private `SidecarCore.framework` for display discovery and connection management. Future macOS updates may change private framework behavior.

Released under the [MIT License](LICENSE).
