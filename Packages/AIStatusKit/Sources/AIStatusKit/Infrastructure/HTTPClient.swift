import Foundation

public struct HTTPResponseData: Sendable {
    public let statusCode: Int
    public let body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

public protocol HTTPRequesting: Sendable {
    func send(_ request: URLRequest, allowLoopbackSelfSignedTLS: Bool) async throws -> HTTPResponseData
}

private final class LoopbackTLSDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let host = challenge.protectionSpace.host
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           (host == "127.0.0.1" || host == "localhost" || host == "::1"),
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

public final class URLSessionHTTPClient: HTTPRequesting, Sendable {
    private let standardSession: URLSession
    private let loopbackSession: URLSession
    private let loopbackDelegate = LoopbackTLSDelegate()

    public init() {
        let standardConfig = URLSessionConfiguration.ephemeral
        standardConfig.timeoutIntervalForRequest = 8
        standardConfig.timeoutIntervalForResource = 8
        self.standardSession = URLSession(configuration: standardConfig)

        let loopbackConfig = URLSessionConfiguration.ephemeral
        loopbackConfig.timeoutIntervalForRequest = 3
        loopbackConfig.timeoutIntervalForResource = 3
        self.loopbackSession = URLSession(
            configuration: loopbackConfig,
            delegate: loopbackDelegate,
            delegateQueue: nil
        )
    }

    public func send(_ request: URLRequest, allowLoopbackSelfSignedTLS: Bool = false) async throws -> HTTPResponseData {
        let session = allowLoopbackSelfSignedTLS ? loopbackSession : standardSession
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return HTTPResponseData(statusCode: http.statusCode, body: data)
    }
}
