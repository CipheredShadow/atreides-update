import Foundation
import JavaScriptCore

/// One plugin of LNReader in an engine of its own. The script waits for its requests, so it has a thread to itself.
final class PluginRuntime: @unchecked Sendable {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    private static let library = Bundle.main.url(forResource: "runtime", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    private let thread = PluginThread()
    private let code: String
    private let storage: PluginStorage
    private let configuration: URLSessionConfiguration

    // Only touched on `thread`
    private var engine: JSValue?
    private var description = Data()
    private var requests: PluginRequests?

    init(code: String, storage: PluginStorage, configuration: URLSessionConfiguration = Web.configuration) {
        self.code = code
        self.storage = storage
        self.configuration = configuration
    }

    /// What the plugin tells about itself, as JSON.
    func describe() async throws -> Data {
        try await onThread {
            _ = try self.loaded()
            return self.description
        }
    }

    /// - Returns: the answer as JSON.
    func call(_ method: String, _ arguments: [String: Any]) async throws -> Data {
        try await onThread { try self.answer(of: self.loaded(), "call", [method, arguments]) }
    }

    /// Finishes what was asked before.
    func close() { thread.stop() }

    deinit { thread.stop() }

    private func onThread(_ work: @escaping () throws -> Data) async throws -> Data {
        let requests = PluginRequests(configuration)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                thread.run {
                    self.requests = requests
                    continuation.resume(with: Result(catching: work))
                    self.requests = nil
                    requests.end()
                }
            }
        } onCancel: {
            requests.cancel()
        }
    }

    private func loaded() throws -> JSValue {
        if let engine { return engine }
        guard let context = JSContext() else { throw Problem(errorDescription: "The plugin engine didn't start") }
        context.setObject(host(in: context), forKeyedSubscript: "host" as NSString)
        context.evaluateScript(Self.library, withSourceURL: URL(string: "runtime.js"))
        if let exception = context.exception { throw Problem(errorDescription: exception.toString()) }
        guard let created = context.objectForKeyedSubscript("folivai"), created.isObject else {
            throw Problem(errorDescription: "The plugin engine didn't start")
        }
        description = try answer(of: created, "load", [code])
        engine = created
        return created
    }

    private func answer(of engine: JSValue, _ function: String, _ arguments: [Any]) throws -> Data {
        let text = engine.invokeMethod(function, withArguments: arguments)?.toString() ?? ""
        if let exception = engine.context.exception {
            engine.context.exception = nil
            throw Problem(errorDescription: exception.toString())
        }
        guard let answer = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw Problem(errorDescription: "The plugin gave no answer")
        }
        if let error = answer["error"] { throw Problem(errorDescription: "\(error)") }
        return try JSONSerialization.data(withJSONObject: answer["value"] ?? NSNull(), options: .fragmentsAllowed)
    }

    /// What the app offers to `novel-runtime`, which passes text as JSON and bytes as Base64.
    private func host(in context: JSContext) -> JSValue? {
        let host = JSValue(newObjectIn: context)
        func offer(_ name: String, _ block: Any) { host?.setObject(block, forKeyedSubscript: name as NSString) }
        let storage = storage

        let startRequest: @convention(block) (String) -> String = { [weak self] in self?.requests?.start($0) ?? "" }
        let awaitResponse: @convention(block) (String) -> String = { [weak self] in
            self?.requests?.await(milliseconds: Double($0) ?? 0) ?? #"{"cancelled":true}"#
        }
        let bodyText: @convention(block) (String, String) -> String = { [weak self] in Self.json(self?.requests?.text($0, charset: $1) ?? "") }
        let bodyBytes: @convention(block) (String) -> String = { [weak self] in self?.requests?.bytes($0).base64EncodedString() ?? "" }
        let decode: @convention(block) (String, String) -> String = { Self.json(Charset.text(Data(base64Encoded: $0) ?? Data(), $1)) }
        let encode: @convention(block) (String, String) -> String = { Charset.data(Self.string($0), $1).base64EncodedString() }
        let readStorage: @convention(block) (String) -> String = { storage.read($0) }
        let writeStorage: @convention(block) (String, String) -> Void = { storage.write($0, $1) }
        let storageKeys: @convention(block) () -> String = { storage.keys }
        let log: @convention(block) (String) -> Void = { _ in }
        let timeZone: @convention(block) () -> String = { TimeZone.current.identifier }

        offer("startRequest", startRequest)
        offer("awaitResponse", awaitResponse)
        offer("bodyText", bodyText)
        offer("bodyBytes", bodyBytes)
        offer("decode", decode)
        offer("encode", encode)
        offer("readStorage", readStorage)
        offer("writeStorage", writeStorage)
        offer("storageKeys", storageKeys)
        offer("log", log)
        offer("timeZone", timeZone)
        return host
    }

    static func json(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    static func string(_ json: String) -> String { (try? JSONDecoder().decode(String.self, from: Data(json.utf8))) ?? "" }
}

/// Parsing deeply nested pages takes more stack than the threads of a queue have.
private final class PluginThread: @unchecked Sendable {
    private let condition = NSCondition()
    private var jobs: [() -> Void] = []
    private var isStopped = false

    init() {
        // Keeps itself until it is stopped
        let thread = Thread { [self] in while let job = next() { autoreleasepool(invoking: job) } }
        thread.stackSize = 8 << 20
        thread.name = "novel-plugin"
        thread.start()
    }

    /// Nothing once it was stopped and did what was asked before.
    private func next() -> (() -> Void)? {
        condition.lock()
        defer { condition.unlock() }
        while jobs.isEmpty {
            if isStopped { return nil }
            condition.wait()
        }
        return jobs.removeFirst()
    }

    func run(_ job: @escaping () -> Void) {
        condition.lock()
        jobs.append(job)
        condition.signal()
        condition.unlock()
    }

    func stop() {
        condition.lock()
        isStopped = true
        condition.signal()
        condition.unlock()
    }
}

/// The requests made during one call of a plugin.
final class PluginRequests: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private struct Body {
        let data: Data
        let charset: String
    }

    private let condition = NSCondition()
    private var answers: [String] = []
    private var bodies: [String: Body] = [:]
    private var staysAtRedirect = Set<Int>()
    private var isCancelled = false
    private var lastId = 0
    private var session: URLSession!

    init(_ configuration: URLSessionConfiguration) {
        super.init()
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    private struct Request: Decodable {
        let url: String
        let method: String
        let headers: [[String]]
        let followRedirects: Bool
        var text: String?
        var bytes: String?
        var form: [[String]]?
        var type: String?
    }

    func start(_ json: String) -> String {
        condition.lock()
        lastId += 1
        let id = "\(lastId)"
        condition.unlock()
        do {
            let asked = try JSONDecoder().decode(Request.self, from: Data(json.utf8))
            let request = try urlRequest(asked)
            condition.lock()
            defer { condition.unlock() }
            // A session that has ended crashes the app when it is asked for more
            guard !isCancelled else { return id }
            let task = session.dataTask(with: request) { [weak self] data, response, error in
                self?.finish(id, data, response as? HTTPURLResponse, error)
            }
            if !asked.followRedirects { staysAtRedirect.insert(task.taskIdentifier) }
            task.resume()
        } catch {
            fail(id, error)
        }
        return id
    }

    private func urlRequest(_ asked: Request) throws -> URLRequest {
        let address = asked.url
        guard let url = URL(string: address) ?? address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)),
              ["http", "https"].contains(url.scheme?.lowercased())
        else { throw PluginRuntime.Problem(errorDescription: "Not a web address: \(address)") }
        var request = URLRequest(url: url)
        request.httpMethod = asked.method
        for header in asked.headers where header.count == 2 {
            let name = header[0].lowercased()
            // Those that depend on how the app sends a request
            if ["host", "connection", "content-length", "accept-encoding"].contains(name) { continue }
            if asked.form != nil, name == "content-type" { continue }
            request.addValue(header[1], forHTTPHeaderField: header[0])
        }
        guard !["GET", "HEAD"].contains(asked.method.uppercased()) else { return request }
        if let form = asked.form {
            let boundary = UUID().uuidString
            var body = Data()
            for field in form where field.count == 2 {
                let name = field[0].replacingOccurrences(of: "\"", with: "%22")
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(field[1])\r\n".utf8))
            }
            if !form.isEmpty {
                body.append(Data("--\(boundary)--\r\n".utf8))
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            }
            request.httpBody = body
        } else {
            request.httpBody = asked.text.map { Data($0.utf8) } ?? asked.bytes.flatMap { Data(base64Encoded: $0) } ?? Data()
            if request.value(forHTTPHeaderField: "Content-Type") == nil, let type = asked.type {
                request.setValue(type, forHTTPHeaderField: "Content-Type")
            }
        }
        return request
    }

    private func finish(_ id: String, _ data: Data?, _ response: HTTPURLResponse?, _ error: Error?) {
        guard let response else { return fail(id, error ?? URLError(.badServerResponse)) }
        let headers = response.allHeaderFields.map { ["\($0.key)", "\($0.value)"] }
        let answer: [String: Any] = [
            "id": id, "status": response.statusCode, "statusText": HTTPURLResponse.localizedString(forStatusCode: response.statusCode),
            "headers": headers, "url": response.url?.absoluteString ?? "",
        ]
        put(answer, Body(data: data ?? Data(), charset: response.textEncodingName ?? "utf-8"), id)
    }

    private func fail(_ id: String, _ error: Error) { put(["id": id, "error": error.localizedDescription], nil, id) }

    private func put(_ answer: [String: Any], _ body: Body?, _ id: String) {
        let text = (try? JSONSerialization.data(withJSONObject: answer)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        condition.lock()
        bodies[id] = body
        answers.append(text)
        condition.signal()
        condition.unlock()
    }

    /// The next response, or nothing when that takes too long. It waits forever if `milliseconds` is negative.
    func await(milliseconds: Double) -> String {
        condition.lock()
        defer { condition.unlock() }
        let end = Date().addingTimeInterval(milliseconds / 1000)
        while answers.isEmpty {
            if milliseconds < 0 { condition.wait() } else if !condition.wait(until: end) { return answers.isEmpty ? "" : answers.removeFirst() }
        }
        return answers.removeFirst()
    }

    func text(_ id: String, charset: String) -> String {
        condition.lock()
        let body = bodies[id]
        condition.unlock()
        return Charset.text(body?.data ?? Data(), charset.isEmpty ? body?.charset ?? "utf-8" : charset)
    }

    func bytes(_ id: String) -> Data {
        condition.lock()
        defer { condition.unlock() }
        return bodies[id]?.data ?? Data()
    }

    func cancel() {
        condition.lock()
        isCancelled = true
        answers.append(#"{"cancelled":true}"#)
        condition.signal()
        condition.unlock()
        session.invalidateAndCancel()
    }

    /// The session keeps its delegate until it is told to end.
    func end() { session.invalidateAndCancel() }

    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        condition.lock()
        let stays = staysAtRedirect.contains(task.taskIdentifier)
        condition.unlock()
        completionHandler(stays ? nil : newRequest)
    }
}

enum Charset {
    static func text(_ data: Data, _ name: String) -> String {
        let encoding = encoding(name)
        let text = encoding == .utf8 ? String(decoding: data, as: UTF8.self) : String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    static func data(_ text: String, _ name: String) -> Data { text.data(using: encoding(name), allowLossyConversion: true) ?? Data(text.utf8) }

    private static func encoding(_ name: String) -> String.Encoding {
        let known = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        return known == kCFStringEncodingInvalidId ? .utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(known))
    }
}

/// What a plugin keeps, apart from its settings, which the user chooses.
struct PluginStorage: @unchecked Sendable {
    let sourceId: Int64
    var defaults = UserDefaults.standard

    private var storedKey: String { "novel_plugin_\(sourceId)" }
    private var settingsKey: String { "source_\(sourceId)" }
    private var stored: [String: String] { defaults.dictionary(forKey: storedKey) as? [String: String] ?? [:] }

    var settings: [String: Any] {
        get { defaults.dictionary(forKey: settingsKey) ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: settingsKey) }
    }

    func read(_ key: String) -> String {
        if let setting = settings[PluginRuntime.string(key)], let data = try? JSONSerialization.data(withJSONObject: ["value": setting]) {
            return String(decoding: data, as: UTF8.self)
        }
        return stored[key] ?? ""
    }

    func write(_ key: String, _ item: String) {
        let name = PluginRuntime.string(key)
        if settings[name] != nil {
            let value = (try? JSONSerialization.jsonObject(with: Data(item.utf8)) as? [String: Any])?["value"]
            settings[name] = value is NSNull ? nil : value
            return
        }
        var stored = stored
        stored[key] = item.isEmpty ? nil : item
        defaults.set(stored, forKey: storedKey)
    }

    var keys: String { "[\(stored.keys.joined(separator: ","))]" }

    func clear() {
        defaults.removeObject(forKey: storedKey)
        defaults.removeObject(forKey: settingsKey)
    }
}
