import Foundation

extension URL {
    /// Takes addresses with characters that older versions of iOS refuse, such as brackets.
    init?(lenient address: String) {
        let escaped = [" ": "%20", "[": "%5B", "]": "%5D", "|": "%7C"].reduce(address) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        self.init(string: escaped)
    }
}

/// Requests to sites, as the browser in the app would make them, so that both share their cookies.
enum Web {
    struct Problem: LocalizedError {
        let status: Int
        var errorDescription: String? {
            switch status {
            case 403, 503: "The site refused the app (\(status)). Opening it in the app's browser can help."
            case 404: "The site doesn't have this page anymore (404)."
            case 429: "The site asks to wait a while (429)."
            default: "The site answered with an error (\(status))."
            }
        }
    }

    static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

    static let configuration: URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.timeoutIntervalForRequest = 40
        return configuration
    }()

    static let session = URLSession(configuration: configuration)

    static func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else { throw Problem(status: status) }
        return data
    }

    static func data(from url: URL, referer: URL? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        if let referer, let host = referer.host { request.setValue("\(referer.scheme ?? "https")://\(host)/", forHTTPHeaderField: "Referer") }
        return try await data(for: request)
    }
}
