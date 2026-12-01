import Foundation

struct GrokBotDesktopStatusDTO: Decodable, Sendable {
    let version: Int?
    let pid: Int?
    let appVersion: String?
    let signedIn: Bool?
}

struct GrokBotWeeklyUsageCacheDTO: Decodable, Sendable {
    struct Value: Decodable, Sendable {
        let kind: String?
        let reading: Reading?
    }

    struct Reading: Decodable, Sendable {
        let usage: Usage?
        let readAtMs: Double?
    }

    struct Usage: Decodable, Sendable {
        let percentUsed: Double?
        let nextResetMs: Double?
        let prepaidBalanceCents: Int?
        let grokPlanLabel: String?
        let unifiedPlanName: String?
        let isTeamSeat: Bool?
        let wouldRefuseSend: Bool?
        let onDemand: OnDemand?
    }

    struct OnDemand: Decodable, Sendable {
        let enabled: Bool?
    }

    let schemaVersion: Int?
    let value: Value?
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

enum Base32FilenameDecoder {
    private static let alphabet: [Character: UInt8] = {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var map: [Character: UInt8] = [:]
        for (idx, ch) in chars.enumerated() {
            map[ch] = UInt8(idx)
        }
        return map
    }()

    static func decodeUTF8(_ input: String) -> String? {
        var bits: UInt32 = 0
        var bitCount = 0
        var bytes: [UInt8] = []
        bytes.reserveCapacity(input.count * 5 / 8)

        for ch in input.uppercased() {
            if ch == "=" { break }
            guard let val = alphabet[ch] else { return nil }
            bits = (bits << 5) | UInt32(val)
            bitCount += 5
            if bitCount >= 8 {
                bitCount -= 8
                bytes.append(UInt8((bits >> UInt32(bitCount)) & 0xFF))
            }
        }
        return String(bytes: bytes, encoding: .utf8)
    }
}
