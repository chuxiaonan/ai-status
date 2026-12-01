import AppKit
import SwiftUI

public struct PopoverView: View {
    @Bindable var store: AppStateStore
    @Environment(\.openSettings) private var openSettings

    public init(store: AppStateStore) {
        self.store = store
    }

    public var body: some View {
        TimelineView(.everyMinute) { timeline in
            VStack(spacing: 0) {
                headerBar(now: timeline.date)
                Divider()
                Group {
                    if store.settings.enabledProviders.isEmpty {
                        Text("未启用任何数据源，请在设置中勾选。")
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
                footerBar
            }
            .frame(width: 348)
            .background(.ultraThinMaterial)
        }
        .onAppear {
            store.handlePopoverOpened()
        }
    }

    private func headerBar(now: Date) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
            Text("AIStatus")
                .font(.system(size: 13.5, weight: .semibold))

            Spacer()

            Text(QuotaEvaluators.formatRelativeUpdated(from: store.lastUpdatedAt, now: now))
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
            .help("手动刷新 (⌘R)")

            Button(action: openSettingsForeground) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("设置与诊断 (⌘,)")
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text("菜单栏:")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Picker("", selection: Binding(
                get: { store.settings.menuBarMode },
                set: { mode in store.updateSettings { $0.menuBarMode = mode } }
            )) {
                ForEach(MenuBarDisplayMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 148)

            Spacer()

            Button("退出") {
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
