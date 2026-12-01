import Foundation

struct GrokBotDesktopStatusDTO: Decodable, Sendable {
    let version: Int?
    let pid: Int?
    let appVersion: String?
    let signedIn: Bool?
}

struct GrokBotUsageLedgerDTO: Decodable, Sendable {
    struct WeeklyPool: Decodable, Sendable {
        let usedPercent: Double?
        let remainingPercent: Double?
        let resetsAt: String?
    }

    struct CreditsInfo: Decodable, Sendable {
        let balanceUSD: Double?
        let onDemandEnabled: Bool?
    }

    let plan: String?
    let weekly: WeeklyPool?
    let credits: CreditsInfo?
}
