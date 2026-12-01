import OSLog

public enum AppLogger {
    public static let coordinator = Logger(subsystem: AppConstants.osLogSubsystem, category: "coordinator")
    public static let codex = Logger(subsystem: AppConstants.osLogSubsystem, category: "codex")
    public static let antigravity = Logger(subsystem: AppConstants.osLogSubsystem, category: "antigravity")
    public static let grokbot = Logger(subsystem: AppConstants.osLogSubsystem, category: "grokbot")
    public static let infra = Logger(subsystem: AppConstants.osLogSubsystem, category: "infra")
    public static let ui = Logger(subsystem: AppConstants.osLogSubsystem, category: "ui")
}
