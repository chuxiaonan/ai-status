import AppKit
import SwiftUI

public struct PopoverView: View {
    @Bindable var store: AppStateStore
    @Environment(\.openSettings) private var openSettings

    public init(store: AppStateStore) {
        self.store = store
    }

    public var body: some View {
        let lang = store.resolvedLanguage
        TimelineView(.everyMinute) { timeline in
            VStack(spacing: 0) {
                headerBar(now: timeline.date, lang: lang)
                Divider()
                Group {
                    if store.settings.enabledProviders.isEmpty {
                        Text(L10n.t("未启用任何数据源，请在设置中勾选。", "No providers enabled. Enable one in Settings.", lang: lang))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(store.settings.enabledProviders) { pid in
                                ProviderCardView(
                                    store: store,
                                    provider: pid,
                                    snapshot: store.snapshots[pid],
                                    isDark: store.isDarkAppearance,
                                    lang: lang,
                                    now: timeline.date,
                                    onRetry: { store.refreshSingle(pid) },
                                    onQuickOpen: { store.openQuickAction(for: pid) },
                                    onOpenSettings: openSettingsForeground
                                )
                            }
                        }
                        .padding(12)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Divider()
                footerBar(lang: lang)
            }
            .frame(width: 348)
            .background(.ultraThinMaterial)
        }
        .onAppear {
            store.handlePopoverOpened()
        }
    }

    private func headerBar(now: Date, lang: ResolvedLanguage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
            Text("AIStatus")
                .font(.system(size: 13.5, weight: .semibold))

            Spacer()

            Text(QuotaEvaluators.formatRelativeUpdated(from: store.lastUpdatedAt, now: now, lang: lang))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                store.manualRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                    .animation(
                        store.isRefreshing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                        value: store.isRefreshing
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r", modifiers: .command)
            .help(L10n.t("手动刷新 (⌘R)", "Refresh Now (⌘R)", lang: lang))

            Button(action: openSettingsForeground) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help(L10n.t("设置与诊断 (⌘,)", "Settings & Doctor (⌘,)", lang: lang))
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    private func footerBar(lang: ResolvedLanguage) -> some View {
        HStack(spacing: 8) {
            Text(L10n.t("菜单栏:", "Menu Bar:", lang: lang))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Picker("", selection: Binding(
                get: { store.settings.menuBarMode },
                set: { mode in store.updateSettings { $0.menuBarMode = mode } }
            )) {
                ForEach(MenuBarDisplayMode.allCases) { mode in
                    Text(L10n.menuBarModeName(mode, lang: lang)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 156)

            Spacer()

            Button(L10n.t("退出", "Quit", lang: lang)) {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    private func openSettingsForeground() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }
}
