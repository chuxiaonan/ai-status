import Foundation

public enum QuotaAlertKind: String, Sendable, Equatable {
    case low20
    case critical5
    case resetRecovered
}

public struct QuotaAlertEvent: Sendable, Equatable {
    public let provider: ProviderID
    public let meterTitle: String
    public let kind: QuotaAlertKind
    public let remainingPercent: Double

    public init(provider: ProviderID, meterTitle: String, kind: QuotaAlertKind, remainingPercent: Double) {
        self.provider = provider
        self.meterTitle = meterTitle
        self.kind = kind
        self.remainingPercent = remainingPercent
    }
}

public struct NotificationPreferences: Sendable, Equatable {
    public let notifyBelow20: Bool
    public let notifyBelow5: Bool
    public let notifyOnReset: Bool

    public init(notifyBelow20: Bool = true, notifyBelow5: Bool = true, notifyOnReset: Bool = false) {
        self.notifyBelow20 = notifyBelow20
        self.notifyBelow5 = notifyBelow5
        self.notifyOnReset = notifyOnReset
    }
}

/// Jitter-safe, idempotent notification deduplicator per doc/03-providers-and-tech-impl.md Section 2.5.
public actor NotificationRuleEngine {
    private struct CycleState: Sendable {
        var resetEpoch: TimeInterval?
        var bucketKey: String
        var warned20: Bool = false
        var warned5: Bool = false
    }

    private var states: [String: CycleState] = [:]

    public init() {}

    public func evaluate(
        snapshot: ProviderSnapshot,
        preferences: NotificationPreferences
    ) -> [QuotaAlertEvent] {
        guard snapshot.freshness.isLive else { return [] }

        var events: [QuotaAlertEvent] = []

        for meter in snapshot.meters {
            let baseKey = "\(snapshot.provider.rawValue).\(meter.id)"
            let currentResetEpoch = meter.resetsAt?.timeIntervalSince1970
            let newBucketKey: String
            if let epoch = currentResetEpoch {
                let bucket = Int(floor(epoch / 300.0))
                newBucketKey = "\(baseKey).\(bucket)"
            } else {
                newBucketKey = "\(baseKey).no_reset"
            }

            var state = states[baseKey] ?? CycleState(
                resetEpoch: currentResetEpoch,
                bucketKey: newBucketKey
            )

            // Detect new reset cycle:
            // - If resetsAt exists: only advance cycle if new resetsAt is > 600s (10 min) later than recorded, OR remaining jumped > 80%
            // - If resetsAt is nil: unlock when remainingPercent > 30%
            var isNewCycle = false
            if let newEpoch = currentResetEpoch, let oldEpoch = state.resetEpoch {
                if (newEpoch - oldEpoch) > 600.0 || (meter.remainingPercent > 80.0 && (state.warned5 || state.warned20)) {
                    isNewCycle = true
                }
            } else if currentResetEpoch == nil {
                if meter.remainingPercent > 30.0 && (state.warned5 || state.warned20) {
                    isNewCycle = true
                }
            } else if state.resetEpoch == nil && currentResetEpoch != nil {
                state.resetEpoch = currentResetEpoch
                state.bucketKey = newBucketKey
            }

            if isNewCycle {
                let wasCritical = state.warned5
                state = CycleState(resetEpoch: currentResetEpoch, bucketKey: newBucketKey)
                if wasCritical && preferences.notifyOnReset && meter.remainingPercent > 80.0 {
                    events.append(
                        QuotaAlertEvent(
                            provider: snapshot.provider,
                            meterTitle: meter.title,
                            kind: .resetRecovered,
                            remainingPercent: meter.remainingPercent
                        )
                    )
                }
            }

            // Threshold evaluation: if jumping straight from 25% to 3%, emit only critical5 (not both)
            if meter.remainingPercent <= 5.0 {
                if !state.warned5 {
                    state.warned5 = true
                    state.warned20 = true
                    if preferences.notifyBelow5 {
                        events.append(
                            QuotaAlertEvent(
                                provider: snapshot.provider,
                                meterTitle: meter.title,
                                kind: .critical5,
                                remainingPercent: meter.remainingPercent
                            )
                        )
                    }
                }
            } else if meter.remainingPercent <= 20.0 {
                if !state.warned20 {
                    state.warned20 = true
                    if preferences.notifyBelow20 {
                        events.append(
                            QuotaAlertEvent(
                                provider: snapshot.provider,
                                meterTitle: meter.title,
                                kind: .low20,
                                remainingPercent: meter.remainingPercent
                            )
                        )
                    }
                }
            }

            states[baseKey] = state
        }

        return events
    }
}
