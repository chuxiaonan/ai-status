import Foundation

public enum ProviderID: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case codex
    case antigravity
    case grokBot

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "OpenAI Codex"
        case .antigravity: return "Google Antigravity"
        case .grokBot: return "Grok Bot"
        }
    }

    public var shortCode: String {
        switch self {
        case .codex: return "Cdx"
        case .antigravity: return "AGY"
        case .grokBot: return "Grk"
        }
    }

    public var symbolName: String {
        switch self {
        case .codex: return "terminal.fill"
        case .antigravity: return "sparkles"
        case .grokBot: return "bolt.circle.fill"
        }
    }

    public var quickOpenURL: URL? {
        switch self {
        case .codex: return URL(string: "https://chatgpt.com/settings/usage")
        case .antigravity: return nil
        case .grokBot: return URL(string: "https://grok.com")
        }
    }

    public var macAppBundlePaths: [String] {
        switch self {
        case .codex: return ["/Applications/Codex.app"]
        case .antigravity: return ["/Applications/Antigravity.app"]
        case .grokBot: return ["/Applications/Grok Bot.app"]
        }
    }
}

public enum UrgencyLevel: Int, Codable, Sendable, Comparable {
    case normal = 0
    case caution = 1
    case critical = 2
    case exhausted = 3

    public static func < (lhs: UrgencyLevel, rhs: UrgencyLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public static func evaluate(remainingPercent: Double) -> UrgencyLevel {
        let clamped = min(100.0, max(0.0, remainingPercent))
        if clamped == 0.0 {
            return .exhausted
        } else if clamped <= 10.0 {
            return .critical
        } else if clamped <= 30.0 {
            return .caution
        } else {
            return .normal
        }
    }
}

public enum PaceStatus: String, Codable, Sendable, Equatable {
    case healthy
    case fastBurn
}

public struct QuotaMeter: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let remainingPercent: Double
    public let resetsAt: Date?
    public let windowDuration: TimeInterval?
    public let isPrimary: Bool

    public init(
        id: String,
        title: String,
        remainingPercent: Double,
        resetsAt: Date? = nil,
        windowDuration: TimeInterval? = nil,
        isPrimary: Bool = true
    ) {
        self.id = id
        self.title = title
        self.remainingPercent = min(100.0, max(0.0, remainingPercent))
        self.resetsAt = resetsAt
        self.windowDuration = windowDuration
        self.isPrimary = isPrimary
    }

    public var urgency: UrgencyLevel {
        UrgencyLevel.evaluate(remainingPercent: remainingPercent)
    }

    public func isResetPassed(now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return now >= resetsAt
    }
}

public struct AuxiliaryCreditInfo: Codable, Sendable, Equatable {
    public let label: String
    public let formattedBalance: String
    public let isOnDemandEnabled: Bool?

    public init(label: String, formattedBalance: String, isOnDemandEnabled: Bool? = nil) {
        self.label = label
        self.formattedBalance = formattedBalance
        self.isOnDemandEnabled = isOnDemandEnabled
    }
}

public enum FreshnessState: Codable, Sendable, Equatable {
    case live
    case cachedOffline(reason: String)
    case authRequired(hint: String)
    case error(message: String)

    public var isLive: Bool {
        if case .live = self { return true }
        return false
    }

    public var isCachedOffline: Bool {
        if case .cachedOffline = self { return true }
        return false
    }
}

public struct ProviderSnapshot: Identifiable, Codable, Sendable, Equatable {
    public var id: ProviderID { provider }
    public let provider: ProviderID
    public let freshness: FreshnessState
    public let planLabel: String?
    public let meters: [QuotaMeter]
    public let auxiliaryCredit: AuxiliaryCreditInfo?
    public let capturedAt: Date

    public init(
        provider: ProviderID,
        freshness: FreshnessState,
        planLabel: String? = nil,
        meters: [QuotaMeter] = [],
        auxiliaryCredit: AuxiliaryCreditInfo? = nil,
        capturedAt: Date = Date()
    ) {
        self.provider = provider
        self.freshness = freshness
        self.planLabel = planLabel
        self.meters = meters
        self.auxiliaryCredit = auxiliaryCredit
        self.capturedAt = capturedAt
    }

    public var hasUsableMeters: Bool {
        !meters.isEmpty && (freshness.isLive || freshness.isCachedOffline)
    }

    public func lowestActiveMeter(now: Date = Date()) -> QuotaMeter? {
        let candidates = meters.filter { meter in
            if freshness.isCachedOffline && meter.isResetPassed(now: now) {
                return false
            }
            return true
        }
        return candidates.min { lhs, rhs in
            if abs(lhs.remainingPercent - rhs.remainingPercent) >= 1.0 {
                return lhs.remainingPercent < rhs.remainingPercent
            }
            let lhsReset = lhs.resetsAt?.timeIntervalSince1970 ?? 0
            let rhsReset = rhs.resetsAt?.timeIntervalSince1970 ?? 0
            return lhsReset > rhsReset
        }
    }
}

public struct DoctorCheckItem: Identifiable, Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case ok
        case warning
        case failed
    }

    public let id: String
    public let title: String
    public let detail: String
    public let status: Status

    public init(id: String = UUID().uuidString, title: String, detail: String, status: Status) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
    }
}

public struct ProviderDoctorReport: Identifiable, Sendable, Equatable {
    public var id: ProviderID { provider }
    public let provider: ProviderID
    public let checks: [DoctorCheckItem]
    public let checkedAt: Date

    public init(provider: ProviderID, checks: [DoctorCheckItem], checkedAt: Date = Date()) {
        self.provider = provider
        self.checks = checks
        self.checkedAt = checkedAt
    }
}
