import Foundation

struct AntigravityQuotaSummaryEnvelopeDTO: Decodable, Sendable {
    struct ResponseBody: Decodable, Sendable {
        let groups: [GroupDTO]?
    }

    struct GroupDTO: Decodable, Sendable {
        let displayName: String?
        let description: String?
        let buckets: [BucketDTO]?
    }

    struct BucketDTO: Decodable, Sendable {
        let bucketId: String?
        let displayName: String?
        let description: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?
    }

    let response: ResponseBody?
    let groups: [GroupDTO]?

    var resolvedGroups: [GroupDTO] {
        response?.groups ?? groups ?? []
    }
}
