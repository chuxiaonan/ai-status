import AppKit
import SwiftUI

public enum QuotaTheme {
    public static func color(for urgency: UrgencyLevel, isDark: Bool) -> Color {
        switch urgency {
        case .normal:
            return isDark ? Color(red: 0.20, green: 0.83, blue: 0.60) : Color(red: 0.06, green: 0.73, blue: 0.51)
        case .caution:
            return isDark ? Color(red: 0.98, green: 0.75, blue: 0.14) : Color(red: 0.85, green: 0.47, blue: 0.02)
        case .critical:
            return isDark ? Color(red: 0.97, green: 0.44, blue: 0.44) : Color(red: 0.86, green: 0.15, blue: 0.15)
        case .exhausted:
            return isDark ? Color(red: 0.94, green: 0.27, blue: 0.27) : Color(red: 0.60, green: 0.11, blue: 0.11)
        }
    }

    public static func offlineColor(isDark: Bool) -> Color {
        isDark ? Color(red: 0.58, green: 0.64, blue: 0.72) : Color(red: 0.39, green: 0.45, blue: 0.55)
    }

    public static func badgeSymbol(for urgency: UrgencyLevel) -> String? {
        switch urgency {
        case .normal: return nil
        case .caution: return "●"
        case .critical: return "▲"
        case .exhausted: return "⊘"
        }
    }
}

@MainActor
public enum StatusBarLabelRenderer {
    public static func renderImage(
        store: AppStateStore
    ) -> NSImage {
        let isDark = store.isDarkAppearance
        let textColor: Color = isDark ? .white : .black
        let bottleneck = store.bottleneck
        let mode = store.settings.menuBarMode

        let useTemplate: Bool
        switch mode {
        case .smartFocus:
            if let b = bottleneck, b.meter.urgency >= .caution {
                useTemplate = false
            } else {
                useTemplate = true
            }
        case .iconOnly:
            if let b = bottleneck, b.meter.urgency >= .caution {
                useTemplate = false
            } else {
                useTemplate = true
            }
        case .compactMulti:
            useTemplate = false
        }

        let content = StatusBarContentView(
            mode: mode,
            showShortCode: store.settings.showShortCodeInFocus,
            enabledProviders: store.settings.enabledProviders,
            snapshots: store.snapshots,
            bottleneck: bottleneck,
            hasCompletedInitialLoad: store.hasCompletedInitialLoad,
            isDark: isDark,
            baseTextColor: useTemplate ? .black : textColor
        )

        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0

        if let nsImage = renderer.nsImage {
            nsImage.isTemplate = useTemplate
            return nsImage
        }

        let fallback = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "AIStatus") ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }
}

private struct StatusBarContentView: View {
    let mode: MenuBarDisplayMode
    let showShortCode: Bool
    let enabledProviders: [ProviderID]
    let snapshots: [ProviderID: ProviderSnapshot]
    let bottleneck: BottleneckSelection?
    let hasCompletedInitialLoad: Bool
    let isDark: Bool
    let baseTextColor: Color

    var body: some View {
        switch mode {
        case .smartFocus:
            smartFocusBody
        case .iconOnly:
            iconOnlyBody
        case .compactMulti:
            compactMultiBody
        }
    }

    private var smartFocusBody: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(baseTextColor)

            if let bottleneck {
                let urgency = bottleneck.meter.urgency
                let accent = urgency >= .caution ? QuotaTheme.color(for: urgency, isDark: isDark) : baseTextColor
                if let badge = QuotaTheme.badgeSymbol(for: urgency) {
                    Text(badge)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(accent)
                }
                if showShortCode {
                    Text(bottleneck.provider.shortCode)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(baseTextColor)
                }
                Text(QuotaEvaluators.formatRemainingPercent(bottleneck.meter.remainingPercent))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            } else {
                Text(hasCompletedInitialLoad ? "--" : "···")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(baseTextColor.opacity(0.65))
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 18)
    }

    private var iconOnlyBody: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: iconSymbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(baseTextColor)
                .frame(width: 20, height: 18)

            if let urgency = bottleneck?.meter.urgency, urgency >= .caution {
                Circle()
                    .fill(QuotaTheme.color(for: urgency, isDark: isDark))
                    .frame(width: 6, height: 6)
                    .offset(x: 1, y: 0)
            }
        }
        .frame(width: 22, height: 18)
    }

    private var iconSymbolName: String {
        guard let pct = bottleneck?.meter.remainingPercent else {
            return "battery.0percent"
        }
        if pct >= 75 { return "battery.100percent.bolt" }
        if pct >= 40 { return "battery.75percent" }
        if pct > 10 { return "battery.25percent" }
        return "battery.0percent"
    }

    private var compactMultiBody: some View {
        HStack(spacing: 6) {
            ForEach(enabledProviders) { pid in
                let snap = snapshots[pid]
                let lowest = snap?.hasUsableMeters == true ? snap?.lowestActiveMeter() : nil
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        Text(pid.shortCode.prefix(2).uppercased())
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(baseTextColor.opacity(0.8))
                        if let lowest {
                            Text(QuotaEvaluators.formatRemainingPercent(lowest.remainingPercent, compact: true))
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(lowest.urgency >= .caution ? QuotaTheme.color(for: lowest.urgency, isDark: isDark) : baseTextColor)
                        } else {
                            Text(hasCompletedInitialLoad ? "--" : "··")
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(baseTextColor.opacity(0.45))
                        }
                    }

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(baseTextColor.opacity(0.18))
                            .frame(width: 28, height: 3)
                        if let lowest {
                            Capsule()
                                .fill(QuotaTheme.color(for: lowest.urgency, isDark: isDark))
                                .frame(width: max(2, 28 * CGFloat(lowest.remainingPercent / 100.0)), height: 3)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 18)
    }
}
