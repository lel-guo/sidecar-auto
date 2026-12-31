import ApplicationServices
import Cocoa
import Foundation
import SidecarCoreKit

private func printUsage() {
    print("""
    SidecarAuto \(SidecarDaemon.version) — Zero-popup automatic Sidecar connector for macOS

    USAGE:
      sidecar-auto run [--mode wired|auto|wireless] [--device NAME ...] [--config PATH] [--log PATH]
      sidecar-auto devices                       List Sidecar devices with live wired/wireless status
      sidecar-auto connect <NAME> [--strict-wired]
      sidecar-auto disconnect <NAME>
      sidecar-auto status                        Show daemon status JSON
      sidecar-auto pause | resume                Pause or resume automatic connections
      sidecar-auto init-config                   Write a default config.json
      sidecar-auto request-ax                    Trigger macOS Accessibility prompt (layer-3 alert fallback)
      sidecar-auto --version | --help

    MODES:
      wired     (default) Connect only when a specific iPad is physically cabled over USB.
                Disconnects cleanly on cable unplug.
      auto      Prefer any USB-wired iPad; fall back to an eligible wireless iPad if none is wired.
      wireless  Connect any eligible wireless-reachable iPad.
    """)
}

private let homeDir = FileManager.default.homeDirectoryForCurrentUser
private let defaultStateDir = homeDir.appendingPathComponent("Library/Application Support/SidecarAuto")
private let defaultConfigURL = defaultStateDir.appendingPathComponent("config.json")
private let defaultLogURL = homeDir.appendingPathComponent("Library/Logs/sidecar-auto.log")

private func parseArgs() -> (subcommand: String, positionals: [String], flags: [String: [String]]) {
    let raw = Array(CommandLine.arguments.dropFirst())
    var subcommand = "run"
    var positionals: [String] = []
    var flags: [String: [String]] = [:]

    var i = 0
    if let first = raw.first, !first.hasPrefix("-") {
        subcommand = first
        i = 1
    }

    let valueFlags: Set<String> = ["--mode", "--device", "--config", "--log", "--state-dir"]
    while i < raw.count {
        let token = raw[i]
        if valueFlags.contains(token), i + 1 < raw.count {
            flags[token, default: []].append(raw[i + 1])
            i += 2
        } else if token.hasPrefix("-") {
            flags[token, default: []].append("true")
            i += 1
        } else {
            positionals.append(token)
            i += 1
        }
    }
    return (subcommand, positionals, flags)
}

let parsed = parseArgs()
if parsed.flags["-h"] != nil || parsed.flags["--help"] != nil {
    printUsage()
    exit(0)
}
if parsed.flags["--version"] != nil {
    print(SidecarDaemon.version)
    exit(0)
}

let stateDir = parsed.flags["--state-dir"]?.last.map { URL(fileURLWithPath: $0) } ?? defaultStateDir
let configURL = parsed.flags["--config"]?.last.map { URL(fileURLWithPath: $0) } ?? stateDir.appendingPathComponent("config.json")
let logURL = parsed.flags["--log"]?.last.map { URL(fileURLWithPath: $0) } ?? defaultLogURL
let pausedURL = stateDir.appendingPathComponent("paused")
let statusURL = stateDir.appendingPathComponent("status.json")

switch parsed.subcommand {
case "devices":
    let snaps = SidecarBridge().fetchSnapshots()
    if snaps.isEmpty {
        print("No Sidecar-capable devices detected.")
        exit(0)
    }
    for s in snaps {
        let flags = [
            s.isWired ? "wired" : nil,
            s.isWireless ? "wireless" : nil,
            s.isConnected ? "connected" : nil
        ].compactMap { $0 }.joined(separator: ",")
        print("\(s.name)\t[\(s.model)]\t(\(flags))\tstatus=0x\(String(s.status, radix: 16))\tid=\(s.id)")
    }
    exit(0)

case "connect":
    guard let name = parsed.positionals.first else {
        fputs("error: missing device name\n", stderr)
        exit(1)
    }
    let strictWired = parsed.flags["--strict-wired"] != nil
    do {
        try SidecarBridge().connect(deviceName: name, strictWired: strictWired)
        print("connected \(name)")
        exit(0)
    } catch {
        fputs("\(error)\n", stderr)
        exit(4)
    }

case "disconnect":
    guard let name = parsed.positionals.first else {
        fputs("error: missing device name\n", stderr)
        exit(1)
    }
    do {
        try SidecarBridge().disconnect(deviceName: name)
        print("disconnected \(name)")
        exit(0)
    } catch {
        fputs("\(error)\n", stderr)
        exit(4)
    }

case "pause":
    try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: pausedURL.path, contents: Data("paused\n".utf8))
    print("paused")
    exit(0)

case "resume":
    try? FileManager.default.removeItem(at: pausedURL)
    print("resumed")
    exit(0)

case "status":
    if let data = try? Data(contentsOf: statusURL), let text = String(data: data, encoding: .utf8) {
        print(text)
    } else {
        print("status.json not found at \(statusURL.path)")
    }
    exit(0)

case "init-config":
    try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(SidecarAutoConfig()) {
        try? data.write(to: configURL, options: .atomic)
        print("Wrote default config to \(configURL.path)")
    }
    exit(0)

case "request-ax":
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    let trusted = AXIsProcessTrustedWithOptions(opts)
    print("axTrusted=\(trusted)")
    exit(0)

case "run":
    var config = SidecarAutoConfig.load(from: configURL)
    if let modeRaw = parsed.flags["--mode"]?.last {
        guard let mode = ConnectionMode(rawValue: modeRaw) else {
            fputs("error: invalid --mode '\(modeRaw)' (expected wired, auto, or wireless)\n", stderr)
            exit(2)
        }
        config.mode = mode
    }
    if let cliDevices = parsed.flags["--device"], !cliDevices.isEmpty {
        config.devices = cliDevices
    }
    if parsed.flags["--strict-wired"] != nil {
        config.strictWiredTransport = true
    }

    signal(SIGTERM, SIG_IGN)
    let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    termSrc.setEventHandler { exit(0) }
    termSrc.resume()

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let daemon = SidecarDaemon(config: config, stateDir: stateDir, logURL: logURL)
    daemon.start()
    app.run()

default:
    fputs("error: unknown command '\(parsed.subcommand)'\n", stderr)
    printUsage()
    exit(2)
}
