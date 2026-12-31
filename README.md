# SidecarAuto

**Zero-popup, self-contained automatic Sidecar connector for macOS.**  
无弹窗、零第三方依赖、理清有线/无线边界的 macOS 随航（Sidecar）自动连接守护程序。

## Why SidecarAuto? / 为什么重写？

Existing Sidecar watcher scripts commonly suffer from three painful macOS traps:

1. **Wrong-iPad USB detection** — Checking if *any* USB device is named `"iPad"` fails when you own multiple iPads (plugging in iPad B triggers wired retries against wireless-only iPad A).
   - **Fix**: Reads each `SidecarDevice`'s exact `status` bitmask directly from `SidecarCore.framework` (`0x04` = USB wired on *this specific iPad*, `0x02` = wireless reachable).
2. **Endless system error popups ("Unable to Connect / Device Not Found")** — macOS's `SidecarDisplayAgent` hardcodes a `CFUserNotification` modal dialog on every failed `connectToDevice` call. Blind 30s/5m retry loops turn that into constant modal spam.
   - **Fix (3-layer zero-popup defense)**:
     1. Exact per-device pre-flight eligibility check before calling connect.
     2. **One-shot per state transition** — if a connect fails, stay silent until the device's transport/cable state actually changes (never retry in a loop).
     3. Optional **scoped Accessibility alert dismisser** — watches `UserNotificationCenter` *only* for 15s after a connect attempt and clicks `OK`/`好` only on Sidecar error dialogs matching the target device (zero idle polling).
3. **macOS `-wired` `RTCP Timeout (-401)` reconnect loop after display sleep/wake** — Forcing `SidecarDisplayConfig.transport = wired` locks `SidecarDisplayAgent` into an experimental state where display wake triggers an endless 3-second `RTCP Timeout` reconnect loop.
   - **Fix**: Separates **trigger policy** (`wired` / `auto` / `wireless`) from **transport lock**. By default, `SidecarAuto` calls macOS's native `connectToDevice:completion:`, which automatically uses USB Direct (`enX` NCM) whenever cabled while avoiding the experimental forced-wired wake loop.

---

## Wired vs. Auto vs. Wireless Modes / 三种模式逻辑

| Mode | Trigger Condition (When to Connect) | Multi-iPad Priority | Cable Unplug Behavior | Lock / Wake Recovery |
|---|---|---|---|---|
| **`wired`** *(default)* | Only when a specific iPad is physically cabled over USB (`status & 0x4 != 0`) | Any cabled iPad (or ordered by `devices` allowlist) | Cleanly disconnects (`disconnectOnUnplug: true`) so it won't silently fall back to Wi-Fi | Recovers once after unlock/wake **only if** it was connected before lock |
| **`auto`** | Prefers any USB-cabled iPad; falls back to an eligible wireless iPad if none is cabled | Wired > Wireless > `devices` allowlist | Keeps session alive over Wi-Fi (no forced disconnect); plugging USB after a wireless failure triggers one fresh attempt | Same one-shot recovery for previously connected sessions |
| **`wireless`** | Any eligible wireless-reachable iPad (`status & 0x2 != 0`) | `devices` allowlist > earliest eligible | N/A | Same one-shot recovery |

**Additional guarantees across all modes:**
- **Respects manual disconnect**: If you manually disconnect Sidecar while unlocked, `SidecarAuto` enters `manual-disconnect` and will not fight you until the cable is replugged.
- **Zero external binaries**: Dynamically talks to macOS `SidecarCore.framework` directly (no `SidecarLauncher` needed), isolating `connect`/`disconnect` in timed self-subprocesses so XPC calls can never hang the daemon.

---

## Build, Test & Install / 构建、测试与安装

Requires macOS 13+ and Swift 5.10+ (Apple Command Line Tools is sufficient — full Xcode not required).

```bash
# Run unit tests (pure PolicyEngine + AlertMatcher state-machine suite)
swift run SidecarCoreKitTests

# Inspect live Sidecar devices and their wired/wireless flags
swift run sidecar-auto devices

# Build .app bundle & install LaunchAgent (default: wired mode)
chmod +x scripts/install.sh scripts/uninstall.sh
./scripts/install.sh --mode wired
```

### Optional: Enable Layer-3 Alert Auto-Dismiss (Accessibility)

```bash
open -n "$HOME/.local/share/sidecar-auto/SidecarAuto.app" --args request-ax
```

Then enable **SidecarAuto** under **System Settings → Privacy & Security → Accessibility**.

### CLI Commands

```bash
sidecar-auto devices                   # List devices with wired/wireless/connected flags
sidecar-auto status                    # Print live daemon status JSON
sidecar-auto pause                     # Temporarily pause auto-connect
sidecar-auto resume                    # Resume auto-connect
sidecar-auto connect "My iPad"         # One-off connect
sidecar-auto disconnect "My iPad"      # One-off disconnect
sidecar-auto init-config               # Generate default config.json
```

### Configuration (`config.json`)

Default path: `~/Library/Application Support/SidecarAuto/config.json`

```json
{
  "alertDismissWindowSeconds": 15,
  "devices": [],
  "disconnectOnLock": false,
  "disconnectOnUnplug": true,
  "mode": "wired",
  "operationTimeoutSeconds": 30,
  "plugSettleSeconds": 3,
  "strictWiredTransport": false,
  "wakeSettleSeconds": 6
}
```

## Architecture / 目录结构

```text
Sources/
├── SidecarCoreKit/
│   ├── Models.swift           # ConnectionMode, Config, DeviceSnapshot, LifecycleState
│   ├── PolicyEngine.swift     # Pure, deterministic state machine (zero I/O)
│   ├── AlertMatcher.swift     # Surgical CN/EN Sidecar error alert matcher
│   ├── SidecarBridge.swift    # Self-contained SidecarCore.framework wrapper
│   ├── AlertDismisser.swift   # Scoped 15s Accessibility alert dismisser
│   └── SystemObservers.swift  # IOKit Apple USB + session lock/wake helpers
└── sidecar-auto/
    ├── Daemon.swift           # Event loop + timed self-subprocess isolation
    └── main.swift             # CLI entry point
Tests/
└── SidecarCoreKitTests/
    └── main.swift             # Deterministic unit tests for all modes & edge cases
```

## License

MIT
