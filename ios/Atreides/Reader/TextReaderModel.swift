import AVFoundation
import SwiftUI
import WebKit

struct ReaderStyle: Equatable {
    enum Theme: String, CaseIterable {
        case paper, white, sepia, gray, night, black

        var colors: (background: UInt32, text: UInt32, accent: UInt32) {
            switch self {
            case .paper: (0xFAF7EE, 0x1E1F18, 0x2C6442)
            case .white: (0xFFFFFF, 0x1A1A1A, 0x2C6442)
            case .sepia: (0xF2E3C6, 0x4A3822, 0x855600)
            case .gray: (0x3A3D39, 0xE2E2DC, 0x9BD3A9)
            case .night: (0x141812, 0xE9E5D8, 0x9BD3A9)
            case .black: (0x000000, 0xCFCFCF, 0x9BD3A9)
            }
        }

        var isDark: Bool { [.gray, .night, .black].contains(self) }
    }

    var theme: Theme
    var size: Double
    var spacing: Double
    var margin: Double
    var usesBookFont: Bool

    var css: String {
        func hex(_ color: UInt32) -> String { String(format: "#%06x", color) }
        return [
            "--reader-background: \(hex(theme.colors.background))", "--reader-text: \(hex(theme.colors.text))",
            "--reader-accent: \(hex(theme.colors.accent))", "--reader-font-size: \(Int(size))px",
            "--reader-line-height: \(spacing)", "--reader-margin: \(Int(margin))px", "--reader-align: start",
            "--reader-font: \(usesBookFont ? "Literata, serif" : "-apple-system, sans-serif")",
        ].joined(separator: "; ")
    }
}

/// What the text reader shows, and what happens to it in the page.
@MainActor
final class TextReaderModel: NSObject, ObservableObject {
    typealias Loader = @MainActor (LibraryItem, Chapter) async throws -> any TextContent

    @Published private(set) var chapter: Chapter
    @Published private(set) var names: [String] = []
    @Published private(set) var place = TextProgress.Place(section: 0, fraction: 0)
    @Published private(set) var problem: String?
    @Published private(set) var isLoading = true
    @Published private(set) var isSpeaking = false
    @Published var showsMenu = true
    @Published var definition: String?
    @Published var editing: Highlight?

    let item: LibraryItem
    /// In the order they are read.
    let chapters: [Chapter]
    let webView: ReaderWebView
    private let library: LibraryStore
    private let load: Loader
    private let files = BookFiles()
    private var content: (any TextContent)?
    private var progress = TextProgress(sectionSizes: [])
    private var style: ReaderStyle
    private var passages: [(start: Int, end: Int)] = []
    private let voice = AVSpeechSynthesizer()
    private var loading: Task<Void, Never>?
    private var readingSince: Date?

    init(_ opened: OpenChapter, library: LibraryStore, style: ReaderStyle, load: @escaping Loader) {
        item = opened.item
        chapter = opened.chapter
        chapters = library.chapters(of: opened.item).reversed()
        self.library = library
        self.style = style
        self.load = load
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: ReaderPage.scheme)
        let bridge = """
        window.Reader = (function () {
          function send(name, value) { webkit.messageHandlers.reader.postMessage({ name: name, value: value === undefined ? null : value }); }
          return {
            onProgress: function (value) { send('progress', value); }, onReady: function () { send('ready'); },
            onTap: function () { send('tap'); }, onNext: function () { send('next'); },
            onHighlight: function (id) { send('highlight', id); }, highlights: function () { return window.shownHighlights || '[]'; }
          };
        })();
        """
        configuration.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = ReaderWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "reader")
        webView.navigationDelegate = self
        webView.onAction = { [weak self] in self?.perform($0) }
        webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
        voice.delegate = self
        open(chapter)
    }

    private var index: Int? { chapters.firstIndex { $0.id == chapter.id } }
    private var nextChapter: Chapter? { index.flatMap { chapters.indices.contains($0 + 1) ? chapters[$0 + 1] : nil } }
    private var previousChapter: Chapter? { index.flatMap { $0 > 0 ? chapters[$0 - 1] : nil } }
    private var sectionCount: Int { content?.sections.count ?? 0 }

    var total: Int { progress.progress(at: place) }
    var hasNext: Bool { place.section + 1 < sectionCount || nextChapter != nil }
    var hasPrevious: Bool { place.section > 0 || previousChapter != nil }

    var title: String {
        if item.type != .book { return chapter.name }
        return names.indices.contains(place.section) ? names[place.section] : item.title
    }

    /// - Parameter atEnd: whether to show the last part of it, for going back to it from the next one.
    func open(_ chapter: Chapter, atEnd: Bool = false) {
        loading?.cancel()
        self.chapter = chapter
        problem = nil
        isLoading = true
        content = nil
        loading = Task {
            do {
                let content = try await load(item, chapter)
                let sections = await Task.detached { content.sections }.value
                try Task.checkCancellation()
                guard !sections.isEmpty else { throw BookFile.Unreadable(errorDescription: "There is no text in this.") }
                self.content = content
                files.content = content
                names = TextContents.names(of: sections.map(\.title))
                progress = TextProgress(sectionSizes: sections.map(\.size))
                isLoading = false
                // A chapter that was finished starts from its beginning again
                let isReread = chapter.isRead && chapter.lastPlace >= TextProgress.maximum
                show(atEnd ? .init(section: sections.count - 1, fraction: 0) : progress.place(at: isReread ? 0 : chapter.lastPlace))
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                problem = error.localizedDescription
            }
        }
    }

    func retry() { open(chapter) }

    func show(_ place: TextProgress.Place, anchor: String? = nil) {
        guard let content, content.sections.indices.contains(place.section) else { return }
        stopSpeaking()
        self.place = place
        do {
            let html = ReaderPage.html(
                body: try content.html(of: place.section), style: style.css, fraction: place.fraction, anchor: anchor, hasNext: hasNext
            )
            webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
            webView.loadHTMLString(html, baseURL: URL(string: ReaderPage.base))
        } catch {
            problem = error.localizedDescription
        }
    }

    func moveForward() {
        if place.section + 1 < sectionCount { return show(.init(section: place.section + 1, fraction: 0)) }
        guard let nextChapter else { return }
        library.setPlace(TextProgress.maximum, isRead: true, of: chapter)
        openOther(nextChapter)
    }

    func moveBack() {
        if place.section > 0 { return show(.init(section: place.section - 1, fraction: 0)) }
        if let previousChapter { openOther(previousChapter, atEnd: true) }
    }

    func openOther(_ other: Chapter, atEnd: Bool = false) {
        countTime()
        let current = (try? library.database.chapter(other.id)) ?? other
        library.addReadingStart(current)
        open(current, atEnd: atEnd)
        startTime()
    }

    // MARK: Time

    func startTime() { readingSince = readingSince ?? Date() }

    /// Adds the time since it was last counted to what was read today.
    func countTime() {
        if let readingSince { library.addReadingTime(Int(Date().timeIntervalSince(readingSince)), of: chapter) }
        readingSince = nil
    }

    func apply(_ style: ReaderStyle) {
        guard style != self.style else { return }
        self.style = style
        webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
        run("applyStyle(\(json(style.css)))")
    }

    // MARK: Highlights

    func paintHighlights() {
        let shown = library.highlights.filter { $0.chapterId == chapter.id && $0.section == place.section }
        let list = shown.map { ["id": $0.id, "start": $0.start ?? 0, "end": $0.end ?? 0, "quote": $0.quote, "color": $0.tint.css] as [String: Any] }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { return }
        run("window.shownHighlights = \(json(String(decoding: data, as: UTF8.self))); window.paintHighlights && paintHighlights()")
    }

    func perform(_ action: ReaderWebView.Action) {
        Task {
            guard let selection = try? await webView.evaluateJavaScript("takeSelection()") as? [String: Any],
                  let quote = selection["quote"] as? String
            else { return }
            if action == .define {
                definition = quote
                return
            }
            guard let start = selection["start"] as? Int, let end = selection["end"] as? Int else { return }
            let fraction = selection["fraction"] as? Double ?? place.fraction
            let highlight = library.save(Highlight(
                itemId: item.id, chapterId: chapter.id, section: place.section, start: start, end: end,
                progress: progress.progress(at: .init(section: place.section, fraction: fraction)), quote: quote, place: title
            ))
            paintHighlights()
            if action == .note { editing = highlight }
        }
    }

    // MARK: Read aloud

    func toggleSpeaking() {
        if isSpeaking { return stopSpeaking() }
        isSpeaking = true
        speakPage()
    }

    private func speakPage() {
        Task {
            guard let found = try? await webView.evaluateJavaScript("passages()") as? [[String: Any]], isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            passages = []
            for passage in found {
                guard let start = passage["start"] as? Int, let end = passage["end"] as? Int, let text = passage["text"] as? String else { continue }
                passages.append((start, end))
                let utterance = NumberedUtterance(string: text)
                utterance.number = passages.count - 1
                voice.speak(utterance)
            }
            if passages.isEmpty { speakNext() }
        }
    }

    private func speakNext() {
        guard isSpeaking, hasNext else { return stopSpeaking() }
        moveForward()
        isSpeaking = true
    }

    func stopSpeaking() {
        guard isSpeaking else { return }
        isSpeaking = false
        voice.stopSpeaking(at: .immediate)
        run("window.hideSpoken && hideSpoken()")
    }

    private func run(_ script: String) { webView.evaluateJavaScript(script + "; null") }

    private func json(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    fileprivate func receive(_ name: String, _ value: Any?) {
        switch name {
        case "progress":
            guard !isLoading, let fraction = value as? Double else { return }
            // The end is a fraction of a point away on some screens
            place.fraction = fraction > 0.995 ? 1 : fraction
            library.setPlace(total, isRead: total >= TextProgress.maximum, of: chapter)
        case "ready":
            paintHighlights()
            if isSpeaking { speakPage() }
        case "tap": showsMenu.toggle()
        case "next": moveForward()
        case "highlight": editing = (value as? String).flatMap(Int64.init).flatMap { id in library.highlights.first { $0.id == id } }
        default: break
        }
    }
}

extension TextReaderModel: WKNavigationDelegate {
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if let path = ReaderPage.path(of: url), let section = content?.sections.firstIndex(where: { $0.path == path }) {
            show(.init(section: section, fraction: 0), anchor: url.fragment?.removingPercentEncoding)
        } else if ["http", "https"].contains(url.scheme) {
            _ = await UIApplication.shared.open(url)
        }
        return .cancel
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) { show(place) }
}

private final class NumberedUtterance: AVSpeechUtterance {
    var number = 0
}

extension TextReaderModel: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let number = (utterance as? NumberedUtterance)?.number ?? 0
        Task { @MainActor in
            guard isSpeaking, passages.indices.contains(number) else { return }
            run("showSpoken(\(passages[number].start), \(passages[number].end))")
        }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let number = (utterance as? NumberedUtterance)?.number ?? 0
        Task { @MainActor in if number == passages.count - 1 { speakNext() } }
    }
}

/// The page holds on to what receives its messages, which would keep the whole reader.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var model: TextReaderModel?

    init(_ model: TextReaderModel) { self.model = model }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let name = body["name"] as? String else { return }
        model?.receive(name, body["value"])
    }
}

/// Serves the images of the text. Nothing else is reachable for it.
private final class BookFiles: NSObject, WKURLSchemeHandler {
    @MainActor var content: (any TextContent)?
    /// Answering a request that was stopped would crash.
    @MainActor private var running = Set<ObjectIdentifier>()

    @MainActor
    func webView(_: WKWebView, start task: WKURLSchemeTask) {
        running.insert(ObjectIdentifier(task))
        let content = content
        Task { @MainActor in
            let url = task.request.url
            let path = url.flatMap(ReaderPage.path(of:)) ?? ""
            let data = path == ReaderPage.fontPath ? Self.font : await Task.detached { await content?.resource(at: path) }.value
            guard running.remove(ObjectIdentifier(task)) != nil else { return }
            guard let url, let data, let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": UTTypeName.of(path), "Access-Control-Allow-Origin": "*"]
            ) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }
    }

    @MainActor
    func webView(_: WKWebView, stop task: WKURLSchemeTask) { running.remove(ObjectIdentifier(task)) }

    private static var font: Data? { Bundle.main.url(forResource: "literata", withExtension: "ttf").flatMap { try? Data(contentsOf: $0) } }
}

private enum UTTypeName {
    static func of(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "svg": "image/svg+xml"
        case "ttf": "font/ttf"
        // The browser finds out which kind of image it is
        default: "image/*"
        }
    }
}

/// Puts the dictionary and highlighting in front of what the system offers for selected text.
final class ReaderWebView: WKWebView {
    enum Action { case define, highlight, note }

    var onAction: (Action) -> Void = { _ in }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let menu = UIMenu(options: .displayInline, children: [
            UIAction(title: "Define") { [weak self] _ in self?.onAction(.define) },
            UIAction(title: "Highlight") { [weak self] _ in self?.onAction(.highlight) },
            UIAction(title: "Add note") { [weak self] _ in self?.onAction(.note) },
        ])
        builder.insertChild(menu, atStartOfMenu: .root)
    }
}
