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
        ("泊车 / 舒适", [
            .init(key: "rearBelt", label: "后排安全带提醒屏蔽", detail: "0x3C2 mux0 占用位读改写 · CAN 本地注入，无需 BLE 设备"),
            .init(key: "autoPark", label: "离车自动泊入", detail: "Walk-Away Autopark · 在座/安全带/关门防中断，泊车由车机 APA 执行"),
        ]),
        ("免重启 / 服务（v22 · v3.48.7）", [
            .init(key: "chinaRestore", label: "恢复 TLSSC", detail: "EAP 补发的前置条件 · 车机唤醒时读配置用"),
            .init(key: "eapNr", label: "0x331 免重启补发", detail: "常电休眠防唤醒门控 · 需连续 2 帧原厂帧确认真唤醒"),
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
                        versionCard
                        featureDetailCard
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
            Text("手机连板子热点 P4-CAN-DE46 / DE63（密码 12345678），或让手机与板子同局域网。走 Wi-Fi HTTP，不用蓝牙。")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: status card
    var statusCard: some View {
        // fwFull / canNReady come from the system stats + cantraffic groups.
        let fwFull = firstStr([["sysVer", "fwFull"], ["system", "fwFull"], ["system", "fwVersion"], ["cantraffic", "fwVersion"]])
        let nBus = firstInt([["cantraffic", "canBusCount"], ["system", "canBusCount"]])
        let c1 = firstBool([["cantraffic", "can1Ready"], ["system", "can1Ready"]])
        let c2 = firstBool([["cantraffic", "can2Ready"], ["system", "can2Ready"]])
        let c3 = firstBool([["cantraffic", "can3Ready"], ["system", "can3Ready"]])
        return VStack(alignment: .leading, spacing: 8) {
            Text("设备状态").font(.headline)
            HStack { Text("固件"); Spacer(); Text(fwFull.isEmpty ? "v3.47.0-Ultra" : fwFull).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            HStack { Text("CAN 总线数"); Spacer(); Text(nBus > 0 ? "\(nBus) 路 TWAI" : "3 路 TWAI").foregroundColor(.secondary) }
            HStack { Text("BODY / CHASSIS / PARTY"); Spacer()
                Text("\(c1 ? "●" : "○") / \(c2 ? "●" : "○") / \(c3 ? "●" : "○")")
                    .foregroundColor((c1 || c2 || c3) ? .green : .secondary) }
        }
        .font(.subheadline)
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: version detail card (v06 firmware tags)
    var versionCard: some View {
        let patch = firstStr([["sysVer", "fwPatch"]])
        let lang = firstStr([["sysVer", "fwLang"]])
        let chip = firstStr([["sysVer", "fwChip"]])
        let date = firstStr([["sysVer", "fwBuildDate"]])
        let model = firstStr([["sysVer", "chipModel"]])
        return VStack(alignment: .leading, spacing: 6) {
            Text("版本详情").font(.headline)
            HStack { Text("App"); Spacer(); Text(api.appVersion).foregroundColor(.secondary) }
            HStack { Text("补丁 / 语言 / 芯片"); Spacer()
                Text("\(patch.isEmpty ? "—" : patch) / \(lang.isEmpty ? "—" : lang) / \(chip.isEmpty ? "—" : chip)")
                    .foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            HStack { Text("编译时间"); Spacer(); Text(date.isEmpty ? "—" : date).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            if !model.isEmpty { HStack { Text("芯片型号"); Spacer(); Text(model).foregroundColor(.secondary) } }
        }
        .font(.subheadline)
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: new-feature capability card (honest limits)
    var featureDetailCard: some View {
        let rbState = firstStr([["rearCfg", "state"]])
        let rbNeedsDongle = firstBool([["rearCfg", "needsTslDongle"]])
        let rbTransport = firstStr([["rearCfg", "transport"]])
        let rbFrame = firstStr([["rearCfg", "writeFrameHex"]])
        let apState = firstStr([["apCfg", "state"]])
        let apPaused = firstBool([["apCfg", "injectionPaused"]])
        let apReady = firstBool([["apCfg", "autoparkReady"]])
        let apParked = firstBool([["apCfg", "autoParked"]])
        // v22: EAP anti-restart replay diagnostics from svcCfg.eap (incl. sleep gate).
        let eapState = firstStr([["svcCfg", "eap", "state"]])
        let eapOn = firstBool([["svcCfg", "eap", "enabled"]])
        let eapCache = firstBool([["svcCfg", "eap", "cacheValid"]])
        let eapBootPrime = firstBool([["svcCfg", "eap", "bootPrimeOk"]])
        let eapReplayOk = firstInt([["svcCfg", "eap", "replayOk"]])
        let eapWake = firstInt([["svcCfg", "eap", "wakeRearms"]])
        let eapCacheHex = firstStr([["svcCfg", "eap", "cacheHex"]])
        let eapGateName = firstStr([["svcCfg", "eap", "gateName"]])
        return VStack(alignment: .leading, spacing: 8) {
            Text("新功能状态（v22）").font(.headline)
            Group {
                Text("后排安全带屏蔽：\(rbState.isEmpty ? "—" : rbState)").font(.subheadline)
                HStack { Text("生效条件"); Spacer()
                    Text(rbNeedsDongle ? "需外部 TSL BLE 设备" : "CAN 本地注入")
                        .foregroundColor(rbNeedsDongle ? .orange : .green).font(.caption) }
                if !rbTransport.isEmpty {
                    Text("传输：\(rbTransport)").font(.caption).foregroundColor(.secondary)
                }
                if !rbFrame.isEmpty {
                    Text("配置帧：\(rbFrame)").font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
            Divider()
            Group {
                Text("离车自动泊入：\(apState.isEmpty ? "—（v17 已升级为 Walk-Away Autopark，详见面板）" : apState)").font(.subheadline)
                HStack {
                    Text("Autopark 就绪 \(apReady ? "●" : "○")").font(.caption)
                    Text("已泊入 \(apParked ? "●" : "○")").font(.caption)
                    Spacer()
                    Text(apPaused ? "注入已暂停" : "注入正常").font(.caption)
                        .foregroundColor(apPaused ? .orange : .green)
                }
                Text("泊车动作由车机 APA 执行；v17 起在座/安全带/关门伪装由 ultra_away_park 管理。").font(.caption).foregroundColor(.secondary)
            }
            Divider()
            Group {
                Text("0x331 免重启补发：\(eapState.isEmpty ? "—" : eapState)").font(.subheadline)
                HStack {
                    Text("补发 \(eapOn ? "开" : "关")").font(.caption)
                    Text("缓存 \(eapCache ? "✓" : "✗")").font(.caption)
                    Text("首帧抢发 \(eapBootPrime ? "✓" : "✗")").font(.caption)
                }
                .foregroundColor(eapOn && eapCache ? .green : .secondary)
                HStack {
                    Text("补发成功 \(eapReplayOk)").font(.caption)
                    Spacer()
                    Text("唤醒补发 \(eapWake) 次").font(.caption).foregroundColor(.blue)
                }
                if !eapGateName.isEmpty {
                    HStack {
                        Text("休眠门控：\(eapGateName)").font(.caption)
                        Spacer()
                        Text(eapGateName == "sleep_blocked" ? "阻止常电循环唤醒" : "正常").font(.caption)
                            .foregroundColor(eapGateName == "sleep_blocked" ? .blue : .green)
                    }
                }
                if !eapCacheHex.isEmpty {
                    Text("写好帧：\(eapCacheHex)").font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                }
                Text("v3.48.5 常电休眠加固：盲发 ≤10s，休眠 ≥6s 后须 2.5s 内连续 ≥2 帧原厂 0x331 才恢复补发。").font(.caption).foregroundColor(.secondary)
            }
        }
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
