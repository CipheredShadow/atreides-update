import AuthenticationServices
import CryptoKit
import Foundation

struct LoginProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// A login on the site of a service, which hands back tokens instead of a password. Uses PKCE, since an app can't keep a
/// secret of its own.
actor OAuthSession {
    struct Config: Sendable {
        var service: String
        var clientId: String
        var redirect: String?
        var authorize: String
        var token: String
        var scope: String?
        var extra: [String: String] = [:]
        /// MyAnimeList only knows the challenge that is the verifier itself.
        var isPlain = false
        var issuer: String?
    }

    struct Tokens: Codable, Equatable {
        var access: String
        var refresh: String?
        var expiresAt: Date
    }

    private struct Answer: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Double?
        let error: String?
    }

    private let config: Config
    private let secrets: Secrets
    private let session: URLSession
    private var renewal: Task<Tokens, Error>?

    init(_ config: Config, secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.config = config
        self.secrets = secrets
        self.session = session
    }

    private var tokens: Tokens? {
        get { secrets.read(config.service).flatMap { try? JSONDecoder().decode(Tokens.self, from: $0) } }
        set { secrets.write(newValue.flatMap { try? JSONEncoder().encode($0) }, config.service) }
    }

    func clear() {
        renewal?.cancel()
        renewal = nil
        tokens = nil
    }

    struct Attempt: Sendable {
        let url: URL
        let state: String
        let verifier: String
    }

    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return encode(Data(bytes))
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    nonisolated func start() -> Attempt {
        let (state, verifier) = (Self.random(), Self.random())
        let challenge = config.isPlain ? verifier : Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        var parts = URLComponents(string: config.authorize)!
        parts.queryItems = [
            .init(name: "client_id", value: config.clientId), .init(name: "response_type", value: "code"),
            .init(name: "state", value: state), .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: config.isPlain ? "plain" : "S256"),
        ]
        if let redirect = config.redirect { parts.queryItems?.append(.init(name: "redirect_uri", value: redirect)) }
        if let scope = config.scope { parts.queryItems?.append(.init(name: "scope", value: scope)) }
        parts.queryItems? += config.extra.map { .init(name: $0.key, value: $0.value) }
        return Attempt(url: parts.url!, state: state, verifier: verifier)
    }

    /// - Parameter answer: the address the service sent the user back to.
    func finish(_ attempt: Attempt, _ answer: URL) async throws {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let result = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard result["state"] == attempt.state else { throw LoginProblem("\(config.service): this login was not started here.") }
        if let error = result["error"] { throw LoginProblem("\(config.service): \(result["error_description"] ?? error)") }
        if let issuer = result["iss"], let expected = config.issuer, issuer != expected {
            throw LoginProblem("\(config.service): the login came from somewhere else.")
        }
        guard let code = result["code"] else { throw LoginProblem("\(config.service): the login was not completed.") }
        var form = ["grant_type": "authorization_code", "code": code, "code_verifier": attempt.verifier]
        form["redirect_uri"] = config.redirect
        let (answer, status) = try await ask(form)
        guard let access = answer?.access_token else { throw LoginProblem("\(config.service): the login failed (\(status)).") }
        tokens = Self.tokens(access, answer, keeping: nil)
    }

    private func ask(_ form: [String: String]) async throws -> (Answer?, Int) {
        var request = URLRequest(url: URL(string: config.token)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setForm(form.merging(["client_id": config.clientId]) { first, _ in first })
        let (data, response) = try await session.data(for: request)
        return (try? JSONDecoder().decode(Answer.self, from: data), (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func tokens(_ access: String, _ answer: Answer?, keeping refresh: String?) -> Tokens {
        Tokens(access: access, refresh: answer?.refresh_token ?? refresh, expiresAt: answer?.expires_in.map { Date().addingTimeInterval($0) } ?? .distantFuture)
    }

    /// - Parameter rejected: a token the service didn't accept anymore.
    func token(rejected: String? = nil) async throws -> String {
        if let renewal { return try await renewal.value.access }
        guard let tokens else { throw expired }
        if tokens.access != rejected, tokens.expiresAt > Date().addingTimeInterval(300) { return tokens.access }
        guard let refresh = tokens.refresh else {
            clear()
            throw expired
        }
        // Sending a used refresh token a second time can end the whole login, so there is only ever one renewal
        let renewal = Task {
            let (answer, status) = try await ask(["grant_type": "refresh_token", "refresh_token": refresh])
            guard let access = answer?.access_token else {
                guard [400, 401].contains(status) else { throw LoginProblem("\(config.service): the login could not be renewed (\(status)).") }
                self.tokens = nil
                throw expired
            }
            let renewed = Self.tokens(access, answer, keeping: refresh)
            self.tokens = renewed
            return renewed
        }
        self.renewal = renewal
        defer { self.renewal = nil }
        return try await renewal.value.access
    }

    private var expired: LoginProblem { LoginProblem("\(config.service): log in again in Settings.") }

    /// Sends `request` with the token.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await send(request) { [session] in try await session.data(for: $0) }
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try await send(request) { [session] in try await session.download(for: $0) }
    }

    private func send<T>(_ request: URLRequest, _ run: (URLRequest) async throws -> (T, URLResponse)) async throws -> (T, HTTPURLResponse) {
        var request = request
        let token = try await token()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var (body, response) = try await run(request)
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            request.setValue("Bearer \(try await self.token(rejected: token))", forHTTPHeaderField: "Authorization")
            (body, response) = try await run(request)
        }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (body, response)
    }
}

extension URLRequest {
    mutating func setForm(_ form: [String: String]) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        httpBody = Data(form.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)
    }
}

/// Shows the login page of a service in the system's own browser sheet.
@MainActor
final class LoginPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// - Returns: where the service sent the user back to, or nil if they closed the page.
    func open(_ url: URL, scheme: String) async throws -> URL? {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { answer, error in
                    if let answer { continuation.resume(returning: answer) } else { continuation.resume(throwing: error ?? URLError(.cancelled)) }
                }
                session.presentationContextProvider = self
                self.session = session
                if !session.start() { self.session = nil }
            }
        } catch ASWebAuthenticationSessionError.canceledLogin {
            return nil
        }
    }

    func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first ?? ASPresentationAnchor()
    }
}
