import Foundation

public struct BottleneckSelection: Sendable, Equatable {
    public let provider: ProviderID
    public let meter: QuotaMeter
    public let isCachedOffline: Bool

    public init(provider: ProviderID, meter: QuotaMeter, isCachedOffline: Bool) {
        self.provider = provider
        self.meter = meter
        self.isCachedOffline = isCachedOffline
    }
}

public enum QuotaEvaluators {
    /// Display rounding rule per doc/01-ui-ux-design.md:
    /// - 0% -> "0%"
    /// - 0 < x < 1 -> "<1%" (or "1%" when compactMode is true)
    /// - 1 <= x <= 100 -> floor(x) to avoid over-reporting remaining quota
    public static func formatRemainingPercent(_ value: Double, compact: Bool = false) -> String {
        let clamped = min(100.0, max(0.0, value))
        if clamped == 0.0 {
            return "0%"
        }
        if clamped < 1.0 {
            return compact ? "1%" : "<1%"
        }
        return "\(Int(floor(clamped)))%"
    }

    /// Evaluates burn pace against elapsed window ratio per doc/03-providers-and-tech-impl.md.
    public static func evaluatePace(meter: QuotaMeter, now: Date = Date()) -> PaceStatus {
        guard let resetsAt = meter.resetsAt,
              let duration = meter.windowDuration,
              duration > 0 else {
            return .healthy
        }

        let remainingSeconds = resetsAt.timeIntervalSince(now)
        let elapsedRatio = min(1.0, max(0.0, 1.0 - (remainingSeconds / duration)))
        let usedRatio = 1.0 - (meter.remainingPercent / 100.0)

        if (usedRatio - elapsedRatio) >= 0.25 && meter.remainingPercent <= 40.0 {
            return .fastBurn
        }
        return .healthy
    }

    /// Elects the single global bottleneck meter across enabled snapshots.
    public static func selectBottleneck(
        snapshots: [ProviderID: ProviderSnapshot],
        enabledOrder: [ProviderID],
        now: Date = Date()
    ) -> BottleneckSelection? {
        var candidates: [BottleneckSelection] = []

        for providerID in enabledOrder {
            guard let snapshot = snapshots[providerID], snapshot.hasUsableMeters else { continue }
            for meter in snapshot.meters {
                if snapshot.freshness.isCachedOffline && meter.isResetPassed(now: now) {
                    continue
                }
                candidates.append(
                    BottleneckSelection(
                        provider: providerID,
                        meter: meter,
                        isCachedOffline: snapshot.freshness.isCachedOffline
                    )
                )
            }
        }

        return candidates.min { lhs, rhs in
            let diff = abs(lhs.meter.remainingPercent - rhs.meter.remainingPercent)
            if diff >= 1.0 {
                return lhs.meter.remainingPercent < rhs.meter.remainingPercent
            }
            // Tie-breaker: prefer meter whose reset time is further in the future (longer wait to recover)
            let lhsReset = lhs.meter.resetsAt?.timeIntervalSince1970 ?? 0
            let rhsReset = rhs.meter.resetsAt?.timeIntervalSince1970 ?? 0
            if lhsReset != rhsReset {
                return lhsReset > rhsReset
            }
            return lhs.meter.remainingPercent < rhs.meter.remainingPercent
        }
    }

    /// Human-readable countdown string for reset times.
    public static func formatResetCountdown(
        resetsAt: Date,
        now: Date = Date(),
        lang: ResolvedLanguage = .zhHans
    ) -> String {
        let delta = resetsAt.timeIntervalSince(now)
        if delta <= 0 {
            return L10n.t("即将重置", "Resetting soon", lang: lang)
        }
        let totalMinutes = Int(delta / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if lang == .zhHans {
            if days > 0 {
                return "\(days)天 \(hours)h 后重置"
            } else if hours > 0 {
                return "\(hours)h \(minutes)m 后重置"
            } else {
                return "\(max(1, minutes))m 后重置"
            }
        } else {
            if days > 0 {
                return "Resets in \(days)d \(hours)h"
            } else if hours > 0 {
                return "Resets in \(hours)h \(minutes)m"
            } else {
                return "Resets in \(max(1, minutes))m"
            }
        }
    }

    public static func formatAbsoluteResetTime(
        resetsAt: Date,
        lang: ResolvedLanguage = .zhHans
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: lang == .zhHans ? "zh_CN" : "en_US")
        if Calendar.current.isDateInToday(resetsAt) {
            formatter.dateFormat = lang == .zhHans ? "今日 HH:mm" : "'Today' HH:mm"
        } else {
            formatter.dateFormat = "EEE HH:mm"
        }
        return lang == .zhHans
            ? formatter.string(from: resetsAt) + " 重置"
            : "Resets " + formatter.string(from: resetsAt)
    }

    public static func formatRelativeUpdated(
        from date: Date?,
        now: Date = Date(),
        lang: ResolvedLanguage = .zhHans
    ) -> String {
        guard let date else { return L10n.t("尚未更新", "Not updated", lang: lang) }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 45 {
            return L10n.t("刚刚更新", "Just now", lang: lang)
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return lang == .zhHans ? "\(minutes) 分钟前" : "\(minutes)m ago"
        }
        let hours = minutes / 60
        return lang == .zhHans ? "\(hours) 小时前" : "\(hours)h ago"
    }
}
