import AppKit
import Foundation
import Network
import ServiceManagement
@preconcurrency import UserNotifications

public final class SystemEnvironmentObserver: @unchecked Sendable {
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.aistatus.network-monitor", qos: .utility)
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    private let onSleep: @Sendable () -> Void
    private let onWake: @Sendable () -> Void
    private let onNetworkChange: @Sendable (Bool) -> Void
    private let onTerminate: @Sendable () -> Void

    public init(
        onSleep: @escaping @Sendable () -> Void,
        onWake: @escaping @Sendable () -> Void,
        onNetworkChange: @escaping @Sendable (Bool) -> Void,
        onTerminate: @escaping @Sendable () -> Void
    ) {
        self.onSleep = onSleep
        self.onWake = onWake
        self.onNetworkChange = onNetworkChange
        self.onTerminate = onTerminate
    }

    public func start() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [onSleep] _ in
            onSleep()
        }

        wakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [onWake] _ in
            onWake()
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [onTerminate] _ in
            onTerminate()
        }

        pathMonitor.pathUpdateHandler = { [onNetworkChange] path in
            onNetworkChange(path.status == .satisfied)
        }
        pathMonitor.start(queue: monitorQueue)
    }

    deinit {
        pathMonitor.cancel()
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }
}

public enum SystemNotificationDispatcher {
    public static func requestPermissionIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                AppLogger.infra.warning("Notification authorization error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public static func deliver(_ event: QuotaAlertEvent) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let lang = AppSettingsSnapshot.load().language.resolved()
        let content = UNMutableNotificationContent()
        let pctText = QuotaEvaluators.formatRemainingPercent(event.remainingPercent)
        switch event.kind {
        case .low20:
            content.title = L10n.t("\(event.provider.displayName) 余量预警", "\(event.provider.displayName) Low Quota", lang: lang)
            content.body = L10n.t(
                "\(event.meterTitle) 当前仅剩 \(pctText)，请注意控制任务节奏。",
                "\(event.meterTitle) has \(pctText) remaining.",
                lang: lang
            )
            content.sound = .default
        case .critical5:
            content.title = L10n.t("\(event.provider.displayName) 即将耗尽", "\(event.provider.displayName) Quota Critical", lang: lang)
            content.body = L10n.t(
                "\(event.meterTitle) 仅剩 \(pctText)，建议切换工具或等待重置。",
                "\(event.meterTitle) is down to \(pctText). Consider switching tools until reset.",
                lang: lang
            )
            content.sound = .defaultCritical
        case .resetRecovered:
            content.title = L10n.t("\(event.provider.displayName) 额度已恢复", "\(event.provider.displayName) Quota Reset", lang: lang)
            content.body = L10n.t(
                "\(event.meterTitle) 已完成周期重置（当前剩余 \(pctText)）。",
                "\(event.meterTitle) has reset (\(pctText) remaining).",
                lang: lang
            )
            content.sound = .default
        }

        let request = UNNotificationRequest(
            identifier: "aistatus.\(event.provider.rawValue).\(event.kind.rawValue).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

public enum LaunchAtLoginManager {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
