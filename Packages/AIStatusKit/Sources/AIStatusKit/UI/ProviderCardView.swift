import SwiftUI

public struct ProviderCardView: View {
    @Bindable var store: AppStateStore
    let provider: ProviderID
    let snapshot: ProviderSnapshot?
    let isDark: Bool
    let lang: ResolvedLanguage
    let now: Date
    let onRetry: () -> Void
    let onQuickOpen: () -> Void
    let onOpenSettings: () -> Void

    private var isExpanded: Bool {
        store.expandedProviders.contains(provider)
    }

    private var isHoveringHeader: Bool {
        store.hoveredHeaderProvider == provider
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            contentBody
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: provider.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(provider.displayName)
                .font(.system(size: 13, weight: .semibold))

            Spacer(minLength: 4)

            if isHoveringHeader {
                HStack(spacing: 6) {
                    Button(action: onRetry) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("重新探测 \(provider.displayName)", "Refresh \(provider.displayName)", lang: lang))

                    Button(action: onQuickOpen) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("打开 \(provider.displayName)", "Open \(provider.displayName)", lang: lang))
                }
                .foregroundStyle(.secondary)
                .transition(.opacity)
            }

            statusPill
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                store.hoveredHeaderProvider = hovering ? provider : (store.hoveredHeaderProvider == provider ? nil : store.hoveredHeaderProvider)
            }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        if let snapshot {
            switch snapshot.freshness {
            case .live:
                Text(localizedPlanLabel(snapshot.planLabel))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            case .cachedOffline(let reason):
                let hhmm = Self.formatHHmm(snapshot.capturedAt)
                Text(lang == .zhHans ? "\(reason) · 缓存 \(hhmm)" : "Offline · Cached \(hhmm)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(QuotaTheme.offlineColor(isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.offlineColor(isDark: isDark).opacity(0.14)))
            case .authRequired:
                Text(L10n.t("需登录 / 配置", "Auth Required", lang: lang))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(QuotaTheme.color(for: .caution, isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.color(for: .caution, isDark: isDark).opacity(0.15)))
            case .error(let msg):
                Text(L10n.t("刷新异常", "Error", lang: lang))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(QuotaTheme.color(for: .critical, isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.color(for: .critical, isDark: isDark).opacity(0.15)))
                    .help(msg)
            }
        } else {
            Text(L10n.t("探测中...", "Probing...", lang: lang))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if let snapshot {
            if !snapshot.meters.isEmpty {
                let primaryMeters = snapshot.meters.filter(\.isPrimary)
                let secondaryMeters = snapshot.meters.filter { !$0.isPrimary }
                let visibleMeters = isExpanded ? snapshot.meters : (primaryMeters.isEmpty ? snapshot.meters : primaryMeters)
                let isDimmed = snapshot.freshness.isCachedOffline

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(visibleMeters) { meter in
                        QuotaMeterRowView(
                            store: store,
                            meter: meter,
                            isDimmedOffline: isDimmed,
                            isDark: isDark,
                            lang: lang,
                            now: now
                        )
                    }

                    if !secondaryMeters.isEmpty {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                if isExpanded {
                                    store.expandedProviders.remove(provider)
                                } else {
                                    store.expandedProviders.insert(provider)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(isExpanded ? L10n.collapseSecondaryPools(lang: lang) : L10n.expandSecondaryPools(secondaryMeters.count, lang: lang))
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if let aux = snapshot.auxiliaryCredit {
                        HStack(spacing: 4) {
                            Text("\(L10n.t(aux.label, "Credits", lang: lang)):")
                                .foregroundStyle(.secondary)
                            Text(localizedBalance(aux.formattedBalance))
                                .fontWeight(.medium)
                            if let onDemand = aux.isOnDemandEnabled {
                                Text("· \(onDemand ? L10n.t("按需超额已开启", "On-Demand On", lang: lang) : L10n.t("未开启按需超额", "On-Demand Off", lang: lang))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 11))
                        .padding(.top, 2)
                    }

                    if case .authRequired(let hint) = snapshot.freshness {
                        authHintRow(hint)
                    }
                }
            } else {
                switch snapshot.freshness {
                case .authRequired(let hint):
                    authHintRow(hint)
                case .cachedOffline(let reason):
                    Text(lang == .zhHans ? "\(reason)，暂无历史缓存数据" : "Offline, no cached snapshot yet.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                case .error(let msg):
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                case .live:
                    Text(L10n.t("当前无活跃限额数据", "No active quota windows.", lang: lang))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text(L10n.t("正在连接本地数据源...", "Connecting to local provider...", lang: lang))
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
        }
    }

    private func authHintRow(_ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.t("前往设置 / 连接诊断", "Open Settings & Doctor", lang: lang)) {
                onOpenSettings()
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func localizedPlanLabel(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else {
            return L10n.t("本地实时", "Live", lang: lang)
        }
        guard lang == .en else { return raw }
        switch raw {
        case "本地实时", "本地连接正常":
            return "Local Live"
        default:
            return raw
        }
    }

    private func localizedBalance(_ raw: String) -> String {
        guard lang == .en else { return raw }
        return raw.replacingOccurrences(of: " 可用", with: " available")
    }

    private static func formatHHmm(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

private struct QuotaMeterRowView: View {
    @Bindable var store: AppStateStore
    let meter: QuotaMeter
    let isDimmedOffline: Bool
    let isDark: Bool
    let lang: ResolvedLanguage
    let now: Date

    private var showAbsoluteReset: Bool {
        store.hoveredMeterID == meter.id
    }

    var body: some View {
        let fillColor = QuotaTheme.color(for: meter.urgency, isDark: isDark)
        let resetPassed = isDimmedOffline && meter.isResetPassed(now: now)
        let pace = isDimmedOffline ? .healthy : QuotaEvaluators.evaluatePace(meter: meter, now: now)
        let pctText = QuotaEvaluators.formatRemainingPercent(meter.remainingPercent)

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(localizedMeterTitle(meter.title))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.remainingLabel(pctText, lang: lang))
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(isDimmedOffline ? Color.secondary : fillColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(fillColor.gradient)
                        .frame(width: max(meter.remainingPercent > 0 ? 4 : 0, geo.size.width * CGFloat(meter.remainingPercent / 100.0)))
                        .animation(.snappy(duration: 0.25), value: meter.remainingPercent)
                }
            }
            .frame(height: 6)
            .opacity(isDimmedOffline ? 0.65 : 1.0)

            HStack {
                if pace == .fastBurn {
                    Label(L10n.t("消耗节奏偏快", "Fast burn rate", lang: lang), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(QuotaTheme.color(for: .caution, isDark: isDark))
                }
                Spacer()
                if resetPassed {
                    Text(L10n.t("✓ 周期已重置（预计恢复 100%）", "✓ Window elapsed (likely reset to 100%)", lang: lang))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(QuotaTheme.color(for: .normal, isDark: isDark))
                } else if let resetsAt = meter.resetsAt {
                    Text(
                        showAbsoluteReset
                            ? QuotaEvaluators.formatAbsoluteResetTime(resetsAt: resetsAt, lang: lang)
                            : QuotaEvaluators.formatResetCountdown(resetsAt: resetsAt, now: now, lang: lang)
                    )
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .onHover { hovering in
                        store.hoveredMeterID = hovering ? meter.id : (store.hoveredMeterID == meter.id ? nil : store.hoveredMeterID)
                    }
                }
            }
        }
    }

    private func localizedMeterTitle(_ raw: String) -> String {
        guard lang == .en else { return raw }
        return raw
            .replacingOccurrences(of: "5 小时窗口 (5h)", with: "5h Rolling Window")
            .replacingOccurrences(of: "每周配额 (Weekly)", with: "Weekly Limit")
            .replacingOccurrences(of: "每周共享额度池", with: "Weekly Shared Pool")
            .replacingOccurrences(of: "模型池", with: "Pool")
            .replacingOccurrences(of: "每周", with: "Weekly")
    }
}
