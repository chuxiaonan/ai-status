import SwiftUI

public struct SettingsView: View {
    @Bindable var store: AppStateStore

    public init(store: AppStateStore) {
        self.store = store
    }

    public var body: some View {
        TabView {
            GeneralSettingsTab(store: store)
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            ProvidersDoctorTab(store: store)
                .tabItem {
                    Label("数据源与诊断", systemImage: "stethoscope")
                }
        }
        .frame(width: 540, height: 430)
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var store: AppStateStore

    var body: some View {
        Form {
            Section("启动与刷新") {
                Toggle("登录 macOS 时自动启动 AIStatus", isOn: $store.launchAtLogin)
                    .onChange(of: store.launchAtLogin) { _, newValue in
                        do {
                            try LaunchAtLoginManager.setEnabled(newValue)
                            store.launchAtLoginError = nil
                        } catch {
                            store.launchAtLoginError = error.localizedDescription
                            store.launchAtLogin = LaunchAtLoginManager.isEnabled
                        }
                    }
                if let launchError = store.launchAtLoginError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Picker("自动刷新间隔", selection: Binding(
                    get: { store.settings.refreshIntervalSeconds },
                    set: { sec in store.updateSettings { $0.refreshIntervalSeconds = sec } }
                )) {
                    Text("1 分钟").tag(60)
                    Text("3 分钟（默认）").tag(180)
                    Text("5 分钟").tag(300)
                    Text("15 分钟").tag(900)
                }
            }

            Section("菜单栏常驻样式") {
                Picker("显示模式", selection: Binding(
                    get: { store.settings.menuBarMode },
                    set: { mode in store.updateSettings { $0.menuBarMode = mode } }
                )) {
                    Text("智能聚焦（默认：图标 + 最紧缺项）").tag(MenuBarDisplayMode.smartFocus)
                    Text("极简纯图标").tag(MenuBarDisplayMode.iconOnly)
                    Text("多指标紧凑并排").tag(MenuBarDisplayMode.compactMulti)
                }

                Toggle("智能聚焦模式下显示工具缩写（Cdx / AGY / Grk）", isOn: Binding(
                    get: { store.settings.showShortCodeInFocus },
                    set: { val in store.updateSettings { $0.showShortCodeInFocus = val } }
                ))
            }

            Section("低余量系统通知") {
                Toggle("配额低于 20% 时发送预警通知", isOn: Binding(
                    get: { store.settings.notifyBelow20 },
                    set: { val in store.updateSettings { $0.notifyBelow20 = val } }
                ))
                Toggle("配额低于 5% 或耗尽时发送紧急通知", isOn: Binding(
                    get: { store.settings.notifyBelow5 },
                    set: { val in store.updateSettings { $0.notifyBelow5 = val } }
                ))
                Toggle("已耗尽配额完成周期重置回满时通知", isOn: Binding(
                    get: { store.settings.notifyOnReset },
                    set: { val in store.updateSettings { $0.notifyOnReset = val } }
                ))
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }
}

private struct ProvidersDoctorTab: View {
    @Bindable var store: AppStateStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("连接体检（Doctor）与数据源覆盖")
                        .font(.headline)
                    Spacer()
                    Button {
                        store.runDoctor()
                    } label: {
                        if store.isRunningDoctor {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("一键体检", systemImage: "stethoscope")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(store.isRunningDoctor)
                }

                if let statusBanner = store.settingsStatusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(ProviderID.allCases) { pid in
                    providerConfigCard(for: pid)
                }
            }
            .padding(16)
        }
        .onAppear {
            for pid in ProviderID.allCases {
                store.binaryPathDrafts[pid] = store.settings.customBinaryPaths[pid] ?? ""
            }
            if store.doctorReports.isEmpty {
                store.runDoctor()
            }
        }
    }

    private func providerConfigCard(for pid: ProviderID) -> some View {
        let isEnabled = store.settings.enabledProviders.contains(pid)
        let report = store.doctorReports.first { $0.provider == pid }
        let hasSecret = store.hasOverrideSecret(for: pid)

        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(pid.displayName, systemImage: pid.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Toggle("启用", isOn: Binding(
                        get: { isEnabled },
                        set: { enabled in
                            store.updateSettings { settings in
                                if enabled {
                                    if !settings.enabledProviders.contains(pid) {
                                        settings.enabledProviders.append(pid)
                                    }
                                } else {
                                    settings.enabledProviders.removeAll { $0 == pid }
                                }
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let report {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.checks) { check in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: iconName(for: check.status))
                                    .foregroundStyle(iconColor(for: check.status))
                                    .font(.system(size: 11))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(check.title).font(.system(size: 11.5, weight: .medium))
                                    Text(check.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                DisclosureGroup("高级覆盖（自定义 CLI 路径 / Keychain 凭证）") {
                    VStack(alignment: .leading, spacing: 8) {
                        if pid != .antigravity {
                            HStack {
                                TextField("自定义 CLI 路径（留空自动探测）", text: Binding(
                                    get: { store.binaryPathDrafts[pid] ?? "" },
                                    set: { store.binaryPathDrafts[pid] = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))

                                Button("保存路径") {
                                    let val = (store.binaryPathDrafts[pid] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.updateSettings { settings in
                                        if val.isEmpty {
                                            settings.customBinaryPaths.removeValue(forKey: pid)
                                        } else {
                                            settings.customBinaryPaths[pid] = val
                                        }
                                    }
                                    store.settingsStatusBanner = "已保存 \(pid.displayName) CLI 路径"
                                }
                                .controlSize(.small)
                            }
                        }

                        HStack {
                            SecureField(
                                hasSecret ? "已存储 Keychain 覆盖凭证（输入新值替换）" : "手动填入覆盖 Token / CSRF（存入 Keychain）",
                                text: Binding(
                                    get: { store.tokenDrafts[pid] ?? "" },
                                    set: { store.tokenDrafts[pid] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))

                            Button("存入 Keychain") {
                                let val = store.tokenDrafts[pid] ?? ""
                                do {
                                    try store.saveOverrideSecret(val, for: pid)
                                    store.tokenDrafts[pid] = ""
                                    store.settingsStatusBanner = "已安全写入 \(pid.displayName) 覆盖凭证到 Keychain"
                                } catch {
                                    store.settingsStatusBanner = "写入 Keychain 失败: \(error.localizedDescription)"
                                }
                            }
                            .controlSize(.small)

                            if hasSecret {
                                Button("清除") {
                                    try? store.clearOverrideSecret(for: pid)
                                    store.settingsStatusBanner = "已清除 \(pid.displayName) Keychain 覆盖凭证"
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 11.5))
            }
            .padding(4)
        }
    }

    private func iconName(for status: DoctorCheckItem.Status) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.octagon.fill"
        }
    }

    private func iconColor(for status: DoctorCheckItem.Status) -> Color {
        switch status {
        case .ok: return .green
        case .warning: return .orange
        case .failed: return .red
        }
    }
}
