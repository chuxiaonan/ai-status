import Foundation

public struct ProviderExecutionContext: Sendable {
    public let customBinaryPath: String?
    public let overrideSecret: String?
    public let environment: [String: String]
    public let language: ResolvedLanguage
    public let now: Date

    public init(
        customBinaryPath: String? = nil,
        overrideSecret: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        language: ResolvedLanguage = .zhHans,
        now: Date = Date()
    ) {
        self.customBinaryPath = customBinaryPath
        self.overrideSecret = overrideSecret
        self.environment = environment
        self.language = language
        self.now = now
    }
}

public enum ProviderFetchResult: Sendable, Equatable {
    case snapshot(ProviderSnapshot)
    case hostOffline(reason: String)
    case authRequired(hint: String)
    case failure(message: String)
}

public protocol QuotaProvider: Sendable {
    var id: ProviderID { get }
    var requiresNetwork: Bool { get }
    func fetchSnapshot(context: ProviderExecutionContext) async -> ProviderFetchResult
    func diagnose(context: ProviderExecutionContext) async -> ProviderDoctorReport
}

public extension QuotaProvider {
    var requiresNetwork: Bool { true }
}
