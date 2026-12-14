import SwiftUI

struct ToggleItem: Identifiable {
    let id = UUID()
    let key: String
    let label: String
    let detail: String
}

struct ActionItem: Identifiable {
    let id = UUID()
    let key: String
    let label: String
    let detail: String
}

struct ContentView: View {
    @StateObject private var api = HTTPManager()
    @State private var parsed: [String: Any] = [:]

    // Mapped to the real v3.47.0-Ultra API. key = HTTPManager switch case.
    let groups: [(String, [ToggleItem])] = [
        ("辅助驾驶 / 解锁", [
            .init(key: "nag", label: "NAG Killer", detail: "方向盘手握提醒抑制（/api/nag/mode）"),
            .init(key: "tlssc", label: "TLSSC", detail: "红绿灯/停车标志控制（召唤分组）"),
            .init(key: "blink", label: "自动转向灯", detail: "NOA 进阶 EAP 变道打灯"),
            .init(key: "s3xy", label: "S3XY 蓝牙按键", detail: "BLE 主机连 S3XY Button"),
        ]),
        ("服务 / 预处理", [
            .init(key: "preheat", label: "电池预热", detail: "开启预热菜单与入口"),
        ]),
    ]

    let actions: [ActionItem] = [
        .init(key: "serviceEnter", label: "进入服务模式", detail: "发送 0x331 等维护帧（单次）"),
        .init(key: "serviceRestore", label: "恢复服务设置", detail: "还原服务模式配置"),
        .init(key: "reinitCan", label: "重新初始化 CAN", detail: "三路 TWAI 重新拉起"),
        .init(key: "resetStats", label: "清零运行统计", detail: "仅统计，不动配置"),
        .init(key: "reboot", label: "重启设备", detail: "重启 P4-CAN"),
    ]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    connectionCard
                    if api.connectionState == "已连接" {
                        statusCard
                        ForEach(groups, id: \.0) { title, items in toggleGroup(title, items) }
                        actionGroup
                    }
                    logCard
                }
                .padding()
            }
            .navigationTitle("P4-CAN Ultra")
            .navigationBarItems(trailing: Button("刷新") { Task { await api.refreshStatus() } })
        }
        .task {
            await api.checkConnection()
            if api.connectionState == "已连接" { await api.refreshStatus() }
        }
        .onChange(of: api.statusJSON) { new in parseStatus(new) }
    }

    // MARK: connection
    var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: api.connectionState == "已连接" ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(api.connectionState == "已连接" ? .green : .secondary)
                Text("状态: \(api.connectionState)").font(.headline)
                Spacer()
                Button(api.connectionState == "已连接" ? "重连" : "连接") {
                    Task { await api.checkConnection() }
                }
                .buttonStyle(.borderedProminent)
            }
            HStack {
                Text("地址").foregroundColor(.secondary)
                Spacer()
                TextField("192.168.4.1", text: $api.host)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .keyboardType(.numbersAndPunctuation)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            Text("先连接板子热点 P4-CAN-XXXX（密码 12345678），或让手机与板子同局域网。")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: status card
    var statusCard: some View {
        // fwVersion/canNReady come from p4CanWriteStatus(), present in the
        // cantraffic group of /api/snapshot (and in system stats).
        let fw = firstStr([["system", "fwVersion"], ["cantraffic", "fwVersion"]])
        let nBus = firstInt([["cantraffic", "canBusCount"], ["system", "canBusCount"]])
        let c1 = firstBool([["cantraffic", "can1Ready"], ["system", "can1Ready"]])
        let c2 = firstBool([["cantraffic", "can2Ready"], ["system", "can2Ready"]])
        let c3 = firstBool([["cantraffic", "can3Ready"], ["system", "can3Ready"]])
        return VStack(alignment: .leading, spacing: 8) {
            Text("设备状态").font(.headline)
            HStack { Text("固件"); Spacer(); Text(fw.isEmpty ? "v3.47.0-Ultra" : fw).foregroundColor(.secondary) }
            HStack { Text("CAN 总线数"); Spacer(); Text(nBus > 0 ? "\(nBus) 路 TWAI" : "3 路 TWAI").foregroundColor(.secondary) }
            HStack { Text("BODY / CHASSIS / PARTY"); Spacer()
                Text("\(c1 ? "●" : "○") / \(c2 ? "●" : "○") / \(c3 ? "●" : "○")")
                    .foregroundColor((c1 || c2 || c3) ? .green : .secondary) }
        }
        .font(.subheadline)
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: toggle group
    func toggleGroup(_ title: String, _ items: [ToggleItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(items) { item in
                Toggle(isOn: Binding(
                    get: { api.toggles[item.key] ?? false },
                    set: { new in
                        Task { await api.setToggle(item.key, new) }
                    }
                )) {
                    VStack(alignment: .leading) {
                        Text(item.label)
                        Text(item.detail).font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: actions
    var actionGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("动作").font(.headline)
            ForEach(actions) { item in
                Button {
                    Task { await api.action(item.key) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.label)
                        Text(item.detail).font(.caption).foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: log
    var logCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("通信日志").font(.headline)
                Spacer()
                Button("清") { api.log = "" }.buttonStyle(.plain)
            }
            Text(api.log.isEmpty ? "—" : api.log)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: helpers
    func parseStatus(_ s: String) {
        guard let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d),
              let dict = obj as? [String: Any] else { return }
        parsed = dict
    }

    func dig(_ path: [String]) -> Any? {
        var cur: Any = parsed
        for k in path {
            guard let d = cur as? [String: Any], let next = d[k] else { return nil }
            cur = next
        }
        return cur
    }

    /// Try several candidate paths, return the first that resolves to a Bool.
    func firstBool(_ paths: [[String]]) -> Bool {
        for p in paths { if let v = dig(p) as? Bool { return v } }
        return false
    }

    func firstInt(_ paths: [[String]]) -> Int {
        for p in paths {
            if let v = dig(p) as? Int { return v }
            if let v = dig(p) as? NSNumber { return v.intValue }
        }
        return 0
    }

    func firstStr(_ paths: [[String]]) -> String {
        for p in paths { if let v = dig(p) as? String { return v } }
        return ""
    }
}
