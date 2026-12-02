import SwiftUI

public struct SettingsView: View {
    @Bindable var store: AppStateStore

    public init(store: AppStateStore) {
        self.store = store
    }

    public var body: some View {
        let lang = store.resolvedLanguage
        TabView {
            GeneralSettingsTab(store: store, lang: lang)
                .tabItem {
                    Label(L10n.t("通用", "General", lang: lang), systemImage: "gearshape")
                }

            ProvidersDoctorTab(store: store, lang: lang)
                .tabItem {
                    Label(L10n.t("数据源与诊断", "Providers & Doctor", lang: lang), systemImage: "stethoscope")
                }
        }
        .frame(width: 540, height: 460)
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var store: AppStateStore
    let lang: ResolvedLanguage

    var body: some View {
        Form {
            Section(L10n.t("语言与外观", "Language", lang: lang)) {
                Picker(L10n.t("界面语言", "Interface Language", lang: lang), selection: Binding(
                    get: { store.settings.language },
                    set: { selected in
                        store.updateSettings { $0.language = selected }
                        if !store.doctorReports.isEmpty {
                            store.runDoctor()
                        }
                    }
                )) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.displayName(in: lang)).tag(option)
                    }
                }
            }

            Section(L10n.t("启动与刷新", "Startup & Polling", lang: lang)) {
                Toggle(L10n.t("登录 macOS 时自动启动 AIStatus", "Launch AIStatus at Login", lang: lang), isOn: $store.launchAtLogin)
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

                Picker(L10n.t("自动刷新间隔", "Refresh Interval", lang: lang), selection: Binding(
                    get: { store.settings.refreshIntervalSeconds },
                    set: { sec in store.updateSettings { $0.refreshIntervalSeconds = sec } }
                )) {
                    ForEach([60, 180, 300, 900], id: \.self) { sec in
                        Text(L10n.refreshIntervalLabel(sec, lang: lang)).tag(sec)
                    }
                }
            }

            Section(L10n.t("菜单栏常驻样式", "Menu Bar Appearance", lang: lang)) {
                Picker(L10n.t("显示模式", "Display Mode", lang: lang), selection: Binding(
                    get: { store.settings.menuBarMode },
                    set: { mode in store.updateSettings { $0.menuBarMode = mode } }
                )) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(L10n.menuBarModeDetailedName(mode, lang: lang)).tag(mode)
                    }
                }

                Toggle(
                    L10n.t("智能聚焦模式下显示工具缩写（Cdx / AGY / Grk）", "Show provider code in Smart Focus (Cdx / AGY / Grk)", lang: lang),
                    isOn: Binding(
                        get: { store.settings.showShortCodeInFocus },
                        set: { val in store.updateSettings { $0.showShortCodeInFocus = val } }
                    )
                )
            }

            Section(L10n.t("低余量系统通知", "Notifications", lang: lang)) {
                Toggle(
                    L10n.t("配额低于 20% 时发送预警通知", "Notify when remaining quota drops below 20%", lang: lang),
                    isOn: Binding(
                        get: { store.settings.notifyBelow20 },
                        set: { val in store.updateSettings { $0.notifyBelow20 = val } }
                    )
                )
                Toggle(
                    L10n.t("配额低于 5% 或耗尽时发送紧急通知", "Critical alert when remaining quota drops below 5%", lang: lang),
                    isOn: Binding(
                        get: { store.settings.notifyBelow5 },
                        set: { val in store.updateSettings { $0.notifyBelow5 = val } }
                    )
                )
                Toggle(
                    L10n.t("已耗尽配额完成周期重置回满时通知", "Notify when depleted quota resets to full", lang: lang),
                    isOn: Binding(
                        get: { store.settings.notifyOnReset },
                        set: { val in store.updateSettings { $0.notifyOnReset = val } }
                    )
                )
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }
}

private struct ProvidersDoctorTab: View {
    @Bindable var store: AppStateStore
    let lang: ResolvedLanguage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.t("连接体检（Doctor）与数据源覆盖", "Diagnostics (Doctor) & Overrides", lang: lang))
                        .font(.headline)
                    Spacer()
                    Button {
                        store.runDoctor()
                    } label: {
                        if store.isRunningDoctor {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(L10n.t("一键体检", "Run Doctor", lang: lang), systemImage: "stethoscope")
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
                    Toggle(L10n.t("启用", "Enabled", lang: lang), isOn: Binding(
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

                DisclosureGroup(L10n.t("高级覆盖（自定义 CLI 路径 / Keychain 凭证）", "Advanced Overrides (CLI Path / Keychain Secret)", lang: lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        if pid != .antigravity {
                            HStack {
                                TextField(
                                    L10n.t("自定义 CLI 路径（留空自动探测）", "Custom CLI binary path (leave blank to auto-detect)", lang: lang),
                                    text: Binding(
                                        get: { store.binaryPathDrafts[pid] ?? "" },
                                        set: { store.binaryPathDrafts[pid] = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))

                                Button(L10n.t("保存路径", "Save Path", lang: lang)) {
                                    let val = (store.binaryPathDrafts[pid] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.updateSettings { settings in
                                        if val.isEmpty {
                                            settings.customBinaryPaths.removeValue(forKey: pid)
                                        } else {
                                            settings.customBinaryPaths[pid] = val
                                        }
                                    }
                                    store.settingsStatusBanner = L10n.t(
                                        "已保存 \(pid.displayName) CLI 路径",
                                        "Saved CLI path for \(pid.displayName)",
                                        lang: lang
                                    )
                                }
                                .controlSize(.small)
                            }
                        }

                        HStack {
                            SecureField(
                                hasSecret
                                    ? L10n.t("已存储 Keychain 覆盖凭证（输入新值替换）", "Keychain secret stored (enter new value to replace)", lang: lang)
                                    : L10n.t("手动填入覆盖 Token / CSRF（存入 Keychain）", "Manual Token / CSRF override (saved in Keychain)", lang: lang),
                                text: Binding(
                                    get: { store.tokenDrafts[pid] ?? "" },
                                    set: { store.tokenDrafts[pid] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))

                            Button(L10n.t("存入 Keychain", "Save to Keychain", lang: lang)) {
                                let val = store.tokenDrafts[pid] ?? ""
                                do {
                                    try store.saveOverrideSecret(val, for: pid)
                                    store.tokenDrafts[pid] = ""
                                    store.settingsStatusBanner = L10n.t(
                                        "已安全写入 \(pid.displayName) 覆盖凭证到 Keychain",
                                        "Saved override secret for \(pid.displayName) to Keychain",
                                        lang: lang
                                    )
                                } catch {
                                    store.settingsStatusBanner = L10n.t(
                                        "写入 Keychain 失败: \(error.localizedDescription)",
                                        "Keychain error: \(error.localizedDescription)",
                                        lang: lang
                                    )
                                }
                            }
                            .controlSize(.small)

                            if hasSecret {
                                Button(L10n.t("清除", "Clear", lang: lang)) {
                                    try? store.clearOverrideSecret(for: pid)
                                    store.settingsStatusBanner = L10n.t(
                                        "已清除 \(pid.displayName) Keychain 覆盖凭证",
                                        "Cleared Keychain override for \(pid.displayName)",
                                        lang: lang
                                    )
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
