import Foundation
import UIKit

/// HTTPManager — P4-CAN-Ultra management client (v22).
///
/// v22 syncs the firmware's v17 / upstream v3.48.7 additions:
///   - 12V constant-power sleep-wake hardening gate (svcCfg.eap.gate / gateName)
///   - Non-recursive mutex re-entry fix eliminates silent 0x331 replay drops
///   - Walk-Away Autopark (ultra_away_park.h) replaces legacy auto-park assist
///
/// v21 synced the firmware's v09/v10/v11 additions:
///   - Rear-belt suppression is now CAN injection on 0x3C2 mux0 (no TSL dongle)
///   - Fixed per-board SSID derived from P4 efuse MAC (P4-CAN-DE46 / DE63)
///   - EAP anti-restart 0x331 replay status incl. wake-rearm count (v11)
///   - Toggle for the 0x331 anti-restart replay (/api/service-mode/eap-nr)
///
/// v20 (kept) synced:
///   - Auto-park assist (DAS Autopark episode gate, 0x39B/0x399)
///   - Structured firmware version string (hy-vNN / language / chip revision)
///
/// The v3.48.7-Ultra firmware serves a Web dashboard + JSON API over the
/// ESP32-C5 ESP-Hosted Wi-Fi AP. The iPhone joins the board's AP
/// (`P4-CAN-XXXX`, password `12345678`) and talks to http://192.168.4.1.
///
/// NOTE: this app talks HTTP over Wi-Fi, NOT Bluetooth. The bundle id keeps
/// the legacy `...ble` suffix so TrollStore upgrades in place.
///
/// No third-party dependencies: URLSession only, so the app keeps working
/// when sideloaded with TrollStore offline.
@MainActor
final class HTTPManager: ObservableObject {
    /// App-level version. Firmware reports its own full string via /api/system/stats.
    let appVersion = "v22"

    @Published var connectionState = "未连接"
    @Published var host: String = "192.168.4.1"
    @Published var log = ""
    @Published var statusJSON = ""
    @Published var isRefreshing = false
    @Published var lastReply = ""

    /// Toggle state cache: key -> desired bool. Derived from snapshot/config endpoints.
    @Published var toggles: [String: Bool] = [:]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 5
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    // MARK: - Connectivity

    func appendLog(_ s: String) {
        let ts = DateFormatter()
        ts.dateFormat = "HH:mm:ss"
        log = "[\(ts.string(from: Date()))] \(s)\n" + log
        if log.count > 6000 { log = String(log.prefix(6000)) }
    }

    /// Check whether the phone is on the board AP / same LAN by pinging heartbeat.
    func checkConnection() async {
        let ok = await heartbeat()
        connectionState = ok ? "已连接" : "未连接"
        appendLog(ok ? "已连接 \(host)" : "无法连接 \(host)（确认已连 P4-CAN 热点）")
        if ok { appendLog("App \(appVersion) · 固件版本见设备状态卡") }
    }

    func heartbeat() async -> Bool {
        let data = await request(path: "/api/snapshot", query: "groups=heartbeat")
        guard let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["ok"] as? Bool == true else { return false }
        return true
    }

    // MARK: - Raw request

    private func request(path: String, query: String? = nil, post: [String: String]? = nil) async -> Data? {
        var comps = URLComponents(string: "http://\(host)\(path)")
        if let q = query {
            comps?.queryItems = q.split(separator: "&").map { item in
                let kv = item.split(separator: "=", maxSplits: 1)
                return URLQueryItem(name: String(kv[0]),
                                    value: kv.count > 1 ? String(kv[1]) : "")
            }
        }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        if let post = post {
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let body = post.map { k, v in
                "\(k.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v)"
            }.joined(separator: "&")
            req.httpBody = body.data(using: .utf8)
        }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                appendLog("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1) \(path)")
                return nil
            }
            return data
        } catch {
            appendLog("请求失败 \(path): \(error.localizedDescription)")
            return nil
        }
    }

    private func post(_ path: String, _ params: [String: String]) async -> String {
        guard let data = await request(path: path, post: params) else {
            lastReply = "失败"
            appendLog("POST \(path) 失败")
            return "失败"
        }
        let s = String(data: data, encoding: .utf8) ?? ""
        lastReply = String(s.prefix(200))
        appendLog("POST \(path) OK")
        return s
    }

    // MARK: - Status

    /// Pull a combined status: telemetry snapshot + exact config endpoints.
    /// v21 adds service-mode stats (EAP anti-restart / wake rearm count).
    func refreshStatus() async {
        isRefreshing = true
        defer { isRefreshing = false }
        let settings = await request(path: "/api/snapshot", query: "groups=settings-lite") ?? Data("{}".utf8)
        let home = await request(path: "/api/snapshot", query: "groups=home-lite") ?? Data("{}".utf8)
        let nagCfg = await request(path: "/api/nag/config") ?? Data("{}".utf8)
        let blinkCfg = await request(path: "/api/blinkA/stats") ?? Data("{}".utf8)
        let rearCfg = await request(path: "/api/rear-belt/stats") ?? Data("{}".utf8)
        let apCfg = await request(path: "/api/ultra/away-park/stats") ?? Data("{}".utf8)
        let sysVer = await request(path: "/api/system/stats", query: "section=system") ?? Data("{}".utf8)
        let svcCfg = await request(path: "/api/service-mode/stats") ?? Data("{}".utf8)

        statusJSON = mergeJSON([
            ("", settings), ("", home),
            ("nagCfg", nagCfg), ("blinkCfg", blinkCfg),
            ("rearCfg", rearCfg), ("apCfg", apCfg), ("sysVer", sysVer),
            ("svcCfg", svcCfg)
        ])

        if let obj = try? JSONSerialization.jsonObject(with: Data(statusJSON.utf8)) as? [String: Any] {
            func flag(_ root: String, _ key: String) -> Bool {
                guard let d = obj[root] as? [String: Any] else { return false }
                return d[key] as? Bool ?? false
            }
            // Nested flag: obj[root][root2][key] (e.g. svcCfg.eap.enabled).
            func flag(_ root: String, _ key: String, root2: String) -> Bool {
                guard let d = obj[root] as? [String: Any],
                      let d2 = d[root2] as? [String: Any] else { return false }
                return d2[key] as? Bool ?? false
            }
            toggles["nag"] = flag("nagCfg", "enabled")
            toggles["blink"] = flag("blinkCfg", "enabled")
            toggles["rearBelt"] = flag("rearCfg", "enabled")
            toggles["autoPark"] = flag("apCfg", "enabled")
            // v21: eap enabled (0x331 replay) + prereq (chinaRestore).
            toggles["eapNr"] = flag("svcCfg", "enabled", root2: "eap")
            toggles["chinaRestore"] = flag("svcCfg", "chinaRestore")
            // settings-lite: summon.tlssc, s3xy.bluetoothEnabled
            if let summon = obj["summon"] as? [String: Any] {
                toggles["tlssc"] = summon["tlssc"] as? Bool ?? false
            }
            if let s3xy = obj["s3xy"] as? [String: Any] {
                toggles["s3xy"] = s3xy["bluetoothEnabled"] as? Bool ?? false
            }
        }
    }

    /// Merge JSON parts under optional roots. Empty root merges keys at top level.
    private func mergeJSON(_ parts: [(String, Data)]) -> String {
        var merged: [String: Any] = [:]
        for (root, data) in parts {
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            if root.isEmpty {
                for (k, v) in obj { merged[k] = v }
            } else {
                merged[root] = obj
            }
        }
        guard let out = try? JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys]) else {
            return "{}"
        }
        return String(data: out, encoding: .utf8) ?? "{}"
    }

    // MARK: - Actions (mapped to the firmware's native API)

    /// Each key maps to the modern API endpoint. Values are the firmware's native args.
    func setToggle(_ key: String, _ on: Bool) async {
        switch key {
        case "nag":
            // NAG killer on/off: /api/nag/update accepts enabled=1|0 (string compare).
            // Do NOT use /api/nag/mode — that selects a config preset (MODE_A/B/C/H).
            await post("/api/nag/update", ["enabled": on ? "1" : "0"])
        case "tlssc":
            await post(on ? "/api/summon/tlssc-enable" : "/api/summon/tlssc-disable", [:])
        case "blink":
            await post(on ? "/api/blinkA/enable" : "/api/blinkA/disable", [:])
        case "s3xy":
            await post(on ? "/api/s3xy/bluetooth-enable" : "/api/s3xy/bluetooth-disable", [:])
        case "preheat":
            await post("/api/features/preheat", ["enabled": on ? "1" : "0"])
        // v21: rear-belt suppression is CAN injection on 0x3C2 mux0
        // (VCLEFT occupancy bits, ON->OFF). No external BLE dongle needed.
        case "rearBelt":
            await post("/api/rear-belt/update", ["enabled": on ? "1" : "0"])
        // v22: firmware v17 upgraded this to Walk-Away Autopark (ultra_away_park.h).
        // Same enabled=1/0 parameter; the car's APA performs the maneuver.
        case "autoPark":
            await post("/api/ultra/away-park/control", ["enabled": on ? "1" : "0"])
        // v21/v22: EAP anti-restart 0x331 replay (v3.48.5 constant-power sleep gate).
        // Prerequisite: "恢复 TLSSC" (chinaRestore) must be enabled too.
        case "eapNr":
            await post("/api/service-mode/eap-nr", ["enabled": on ? "1" : "0"])
        // v21: restore TLSSC — the prerequisite for EAP replay to take effect.
        case "chinaRestore":
            await post("/api/service-mode/restore", ["enabled": on ? "1" : "0"])
        default:
            appendLog("未知开关 \(key)")
            return
        }
        toggles[key] = on
        await refreshStatus()
    }

    /// One-shot actions that have no persistent toggle.
    func action(_ key: String) async {
        switch key {
        case "serviceEnter":
            await post("/api/service-mode/enter", [:])
        case "serviceRestore":
            await post("/api/service-mode/restore", ["enabled": "1"])
        case "reboot":
            await post("/api/system/reboot", [:])
        case "resetStats":
            await post("/api/system/reset-stats", [:])
        case "reinitCan":
            await post("/api/system/reinit-can", [:])
        default:
            appendLog("未知动作 \(key)")
        }
    }

    /// Send a raw dashboard-style command. Kept for backwards compatibility with
    /// the old app's `sendCommand("{\"cmd\":...}")` call sites; maps known keys.
    func sendCommand(_ json: String) async {
        guard let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cmd = obj["cmd"] as? String else {
            appendLog("无效命令 \(json)")
            return
        }
        let value = obj["value"] as? Bool ?? true
        if cmd == "status" {
            await refreshStatus()
        } else if cmd == "force" {
            await post("/api/service-mode/enter", [:])
        } else {
            await setToggle(cmd, value)
        }
    }
}
