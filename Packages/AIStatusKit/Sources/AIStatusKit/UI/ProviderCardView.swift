import SwiftUI

public struct ProviderCardView: View {
    @Bindable var store: AppStateStore
    let provider: ProviderID
    let snapshot: ProviderSnapshot?
    let isDark: Bool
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
                    .help("重新探测 \(provider.displayName)")

                    Button(action: onQuickOpen) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help("打开 \(provider.displayName)")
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
                Text(snapshot.planLabel ?? "本地实时")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            case .cachedOffline(let reason):
                let hhmm = Self.formatHHmm(snapshot.capturedAt)
                Text("\(reason) · 缓存 \(hhmm)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(QuotaTheme.offlineColor(isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.offlineColor(isDark: isDark).opacity(0.14)))
            case .authRequired:
                Text("需登录 / 配置")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(QuotaTheme.color(for: .caution, isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.color(for: .caution, isDark: isDark).opacity(0.15)))
            case .error(let msg):
                Text("刷新异常")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(QuotaTheme.color(for: .critical, isDark: isDark))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(QuotaTheme.color(for: .critical, isDark: isDark).opacity(0.15)))
                    .help(msg)
            }
        } else {
            Text("探测中...")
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
                                Text(isExpanded ? "收起次要模型池" : "展开其余 \(secondaryMeters.count) 个模型池")
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if let aux = snapshot.auxiliaryCredit {
                        HStack(spacing: 4) {
                            Text("\(aux.label):")
                                .foregroundStyle(.secondary)
                            Text(aux.formattedBalance)
                                .fontWeight(.medium)
                            if let onDemand = aux.isOnDemandEnabled {
                                Text("· \(onDemand ? "按需超额已开启" : "未开启按需超额")")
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
                    Text("\(reason)，暂无历史缓存数据")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                case .error(let msg):
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                case .live:
                    Text("当前无活跃限额数据")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("正在连接本地数据源...")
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
            Button("前往设置 / 连接诊断") {
                onOpenSettings()
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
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
    let now: Date

    private var showAbsoluteReset: Bool {
        store.hoveredMeterID == meter.id
    }

    var body: some View {
        let fillColor = QuotaTheme.color(for: meter.urgency, isDark: isDark)
        let resetPassed = isDimmedOffline && meter.isResetPassed(now: now)
        let pace = isDimmedOffline ? .healthy : QuotaEvaluators.evaluatePace(meter: meter, now: now)

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(meter.title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("剩余 \(QuotaEvaluators.formatRemainingPercent(meter.remainingPercent))")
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
                    Label("消耗节奏偏快", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(QuotaTheme.color(for: .caution, isDark: isDark))
                }
                Spacer()
                if resetPassed {
                    Text("✓ 周期已重置（预计恢复 100%）")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(QuotaTheme.color(for: .normal, isDark: isDark))
                } else if let resetsAt = meter.resetsAt {
                    Text(
                        showAbsoluteReset
                            ? QuotaEvaluators.formatAbsoluteResetTime(resetsAt: resetsAt)
                            : QuotaEvaluators.formatResetCountdown(resetsAt: resetsAt, now: now)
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
}
