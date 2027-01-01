import XCTest
@testable import Atreides

/// Answers requests without a network.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var answer: (URLRequest) -> (Int, [String: String], Data) = { _ in (404, [:], Data()) }

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host != "never.example" else { return }
        let (status, headers, data) = Self.answer(request)
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class PluginTests: XCTestCase {
    private let plugin = """
    "use strict";
    var fetchApi = require("@libs/fetch").fetchApi;
    var cheerio = require("cheerio");
    var storage = require("@libs/storage").storage;
    // As the plugins are published, which the engine doesn't run native async functions of
    function go(body) {
      return new Promise(function (resolve, reject) {
        var steps = body();
        function next(value) {
          try { var step = steps.next(value); } catch (error) { return reject(error); }
          if (step.done) resolve(step.value); else Promise.resolve(step.value).then(next, reject);
        }
        next();
      });
    }
    class Plugin {
      constructor() {
        this.id = "fixture"; this.name = "Fixture"; this.version = "1.0.0"; this.site = "https://novels.example/";
        this.filters = { order: { type: "Picker", label: "Order", value: "new", options: [{ label: "New", value: "new" }] } };
        this.imageRequestInit = { headers: { Referer: "https://novels.example/" } };
      }
      popularNovels(page, options) {
        var site = this.site;
        return go(function* () {
        var body = yield (yield fetchApi(site + "list?page=" + page + "&order=" + options.filters.order.value)).text();
        var $ = cheerio.load(body);
        return $("a").map(function () { return { name: $(this).text(), path: $(this).attr("href") }; }).get();
        });
      }
      parseNovel(path) {
        var site = this.site;
        return go(function* () {
        storage.set("last", path);
        yield new Promise(function (resolve) { setTimeout(resolve, 20); });
        var found = yield Promise.all([1, 2, 3].map(n => fetchApi("https://novels.example/c" + n).then(r => r.json())));
        return { path: path, name: storage.get("last"), chapters: found.map(c => ({ name: c.name, path: "/c" + c.n, chapterNumber: c.n })) };
        });
      }
      parseChapter(path) { return go(function* () { return yield (yield fetchApi("https://never.example/" + path)).text(); }); }
      searchNovels(term) { return go(function* () { throw new Error("No search for " + term); }); }
    }
    exports.default = new Plugin();
    """

    private func runtime() -> PluginRuntime {
        StubProtocol.answer = { request in
            let url = request.url!
            if url.path == "/list" {
                return (200, ["Content-Type": "text/html; charset=utf-8"], Data("<a href='/n/1'>Дозор \(url.query ?? "")</a>".utf8))
            }
            let number = url.lastPathComponent.dropFirst()
            return (200, ["Content-Type": "application/json"], Data("{\"n\":\(number),\"name\":\"Chapter \(number) “é”\"}".utf8))
        }
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return PluginRuntime(code: plugin, storage: PluginStorage(sourceId: 1, defaults: defaults), configuration: StubProtocol.configuration)
    }

    private func json(_ data: Data) throws -> JSON { try JSONDecoder().decode(JSON.self, from: data) }

    func testRunsAPlugin() async throws {
        let runtime = runtime()
        defer { runtime.close() }
        let details = try JSONDecoder().decode(NovelPlugin.Details.self, from: await runtime.describe())
        XCTAssertEqual(details.filters.map(\.key), ["order"])
        XCTAssertEqual(details.imageHeaders["Referer"], "https://novels.example/")

        let listed = try json(await runtime.call("popular", ["page": 2, "latest": false, "filters": [String: Any]()]))
        guard case let .list(novels) = listed else { return XCTFail("\(listed)") }
        XCTAssertEqual(novels[0]["name"], .text("Дозор page=2&order=new"))
        XCTAssertEqual(novels[0]["path"], .text("/n/1"))

        let novel = try json(await runtime.call("novel", ["path": "/n/1", "withChapters": true]))
        XCTAssertEqual(novel["name"], .text("/n/1"))
        guard case let .list(chapters)? = novel["chapters"] else { return XCTFail("\(novel)") }
        XCTAssertEqual(chapters.map { $0["name"] }, [1, 2, 3].map { .text("Chapter \($0) “é”") })
        XCTAssertEqual(chapters[2]["url"], .text("https://novels.example//c3"))
    }

    func testTellsWhatWentWrongAndGoesOn() async throws {
        let runtime = runtime()
        defer { runtime.close() }
        do {
            _ = try await runtime.call("search", ["query": "x", "page": 1])
            XCTFail("It has no search")
        } catch {
            XCTAssertEqual(error.localizedDescription, "No search for x")
        }
        _ = try await runtime.call("popular", ["page": 1, "latest": true, "filters": [String: Any]()])
    }

    func testStopsWaitingWhenItIsCancelled() async throws {
        let runtime = runtime()
        defer { runtime.close() }
        let task = Task { try await runtime.call("chapter", ["path": "x"]) }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get())
        _ = try await runtime.call("popular", ["page": 1, "latest": true, "filters": [String: Any]()])
    }

    func testSourceIdsAreThoseOfAndroid() {
        XCTAssertEqual(NovelSourceId.of("novelbin"), 5_642_824_011_655_301_577)
        XCTAssertTrue(NovelSourceId.contains(NovelSourceId.of("x")))
        XCTAssertFalse(NovelSourceId.contains(SourceId.paper))
    }

    func testKeepsSettingsApartFromStorage() {
        let storage = PluginStorage(sourceId: 1, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        storage.settings = ["adult": true]
        XCTAssertEqual(storage.read("\"adult\""), "{\"value\":true}")
        storage.write("\"token\"", "{\"value\":\"a\"}")
        XCTAssertEqual(storage.read("\"token\""), "{\"value\":\"a\"}")
        XCTAssertEqual(storage.keys, "[\"token\"]")
        storage.write("\"token\"", "")
        XCTAssertEqual(storage.keys, "[]")
    }

    /// Every plugin of the repository, which CI puts here when it is asked to.
    func testEveryPluginLoads() async throws {
        let folder = URL(fileURLWithPath: "/tmp/novel-plugins")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        try XCTSkipIf(files.isEmpty, "No plugins to load")
        var failures: [String] = []
        for file in files {
            let storage = PluginStorage(sourceId: 1, defaults: UserDefaults(suiteName: "plugins")!)
            let runtime = PluginRuntime(code: try String(contentsOf: file, encoding: .utf8), storage: storage)
            do { _ = try await runtime.describe() } catch { failures.append("\(file.lastPathComponent): \(error.localizedDescription)") }
            runtime.close()
        }
        print("PLUGINS loaded \(files.count - failures.count) of \(files.count)")
        XCTAssertEqual(failures, [])
    }

    /// Sites can be down or refuse the computers this runs on, so one that works is enough.
    @MainActor
    func testReadsANovelFromItsSite() async throws {
        let folder = URL(fileURLWithPath: "/tmp/novel-plugins")
        let listings = try? JSONDecoder().decode([NovelListing].self, from: Data(contentsOf: URL(fileURLWithPath: "/tmp/plugins.json")))
        try XCTSkipIf(listings == nil, "No plugins to read with")
        var hasRead = false
        for id in ["royalroad", "yomou.syosetu", "scribblehub", "novelbin", "FWN.com", "novelfull"] {
            guard let listing = listings?.first(where: { $0.id.lowercased() == id.lowercased() }) else {
                print("PLUGINS live \(id): not in the list")
                continue
            }
            let novels = NovelStore(library: LibraryStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            do {
                try await novels.install(listing, source: String(contentsOf: folder.appendingPathComponent("\(listing.id).js"), encoding: .utf8))
                let source = NovelSourceId.of(listing.id)
                let found = try await novels.novels(of: source, .popular, page: 1)
                guard let first = found.first else {
                    print("PLUGINS live \(id): no novels")
                    continue
                }
                let item = try novels.library.database.keep(first)
                novels.library.setInLibrary(true, item)
                _ = try await novels.update(item)
                guard let chapter = novels.library.item(item.id).flatMap({ novels.library.nextChapter(of: $0) }) else {
                    print("PLUGINS live \(id): no chapters")
                    continue
                }
                let text = TextSearch.text(of: try await novels.text(of: chapter, source: source).html(of: 0))
                print("PLUGINS live \(id): \(found.count) novels, \(novels.library.chapters(of: item).count) chapters, \(text.count) letters")
                hasRead = hasRead || text.count > 200
            } catch {
                print("PLUGINS live \(id): \(error.localizedDescription)")
            }
        }
        XCTAssertTrue(hasRead)
    }
}
