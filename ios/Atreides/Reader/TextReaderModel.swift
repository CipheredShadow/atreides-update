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
    var isJustified = false

    var css: String {
        func hex(_ color: UInt32) -> String { String(format: "#%06x", color) }
        return [
            "--reader-background: \(hex(theme.colors.background))", "--reader-text: \(hex(theme.colors.text))",
            "--reader-accent: \(hex(theme.colors.accent))", "--reader-font-size: \(Int(size))px",
            "--reader-line-height: \(spacing)", "--reader-margin: \(Int(margin))px", "--reader-align: \(isJustified ? "justify" : "start")",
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
    @Published private(set) var isScrolling = false
    /// Where the reader was before going somewhere else in the same text.
    @Published private(set) var wayBack: TextProgress.Place?
    @Published private var minutes = 0.0
    @Published var showsMenu = true
    @Published var definition: String?
    @Published var editing: Highlight?
    /// A conversation of the Circle that was tapped.
    @Published var thread: String?
    @Published var composing: CirclePage.Anchor?

    let item: LibraryItem
    /// In the order they are read.
    let chapters: [Chapter]
    let webView: ReaderWebView
    /// The Circle, for a reader that was opened through it.
    private let circle: CircleStore?
    private var goal: String?
    private var highlight: Highlight?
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

    init(_ opened: OpenChapter, library: LibraryStore, circle: CircleStore? = nil, style: ReaderStyle, load: @escaping Loader) {
        item = opened.item
        chapter = opened.chapter
        chapters = library.chapters(of: opened.item).reversed()
        self.library = library
        self.circle = opened.isInCircle ? circle : nil
        goal = opened.thread
        highlight = opened.highlight
        self.style = style
        self.load = load
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: ReaderPage.scheme)
        let bridge = """
        window.Reader = (function () {
          function send(name, value) { webkit.messageHandlers.reader.postMessage({ name: name, value: value === undefined ? null : value }); }
          return {
            onProgress: function (value) { send('progress', value); }, onReady: function () { send('ready'); },
            onTap: function () { send('tap'); }, onNext: function () { send('next'); }, onScrollEnd: function () { send('scrollEnd'); },
            onHighlight: function (id) { send('highlight', id); }, highlights: function () { return window.shownHighlights || '[]'; }
          };
        })();
        """
        configuration.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = ReaderWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "reader")
        webView.navigationDelegate = self
        webView.comments = self.circle != nil
        webView.onAction = { [weak self] in self?.perform($0) }
        webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
        voice.delegate = self
        open(chapter)
    }

    private var index: Int? { chapters.firstIndex { $0.id == chapter.id } }
    private var nextChapter: Chapter? { index.flatMap { chapters.indices.contains($0 + 1) ? chapters[$0 + 1] : nil } }
    private var previousChapter: Chapter? { index.flatMap { $0 > 0 ? chapters[$0 - 1] : nil } }
    private var sectionCount: Int { content?.sections.count ?? 0 }

    /// How long the rest of what is open takes to read.
    var minutesLeft: Int { Int((minutes * (1 - place.fraction)).rounded()) }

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
        wayBack = nil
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
                if let anchor = threads.first(where: { $0.id == goal })?.anchor {
                    goal = nil
                    return show(progress.place(at: anchor.progress))
                }
                if let highlight, let section = highlight.section, sections.indices.contains(section) {
                    self.highlight = nil
                    return show(.init(section: section, fraction: 0), anchor: "highlight-\(highlight.id)")
                }
                show(atEnd ? .init(section: sections.count - 1, fraction: 0) : progress.place(at: isReread ? 0 : chapter.lastPlace))
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                problem = error.localizedDescription
            }
        }
    }

    func retry() { open(chapter) }

    func show(_ match: TextMatch) { jump(to: .init(section: match.section, fraction: 0), found: match) }

    /// Goes to another place, from which the reader can return.
    func jump(to other: TextProgress.Place, anchor: String? = nil, found: TextMatch? = nil) {
        wayBack = wayBack ?? place
        show(other, anchor: anchor, found: found)
    }

    func goBack() {
        if let wayBack { show(wayBack) }
        wayBack = nil
    }

    func stayHere() { wayBack = nil }
    var wayBackPercent: Int { wayBack.map { progress.progress(at: $0) * 100 / TextProgress.maximum } ?? 0 }

    // MARK: Auto scroll

    func toggleScrolling() {
        isScrolling.toggle()
        if isScrolling { showsMenu = false }
        keepScrolling()
    }

    private func keepScrolling() {
        let speed = UserDefaults.standard.object(forKey: "scroll_speed") as? Double ?? 30
        run("window.autoScroll && autoScroll(\(isScrolling ? speed : 0))")
    }

    /// Every place with the words, or the first 200 of them.
    func search(_ query: String) async -> [TextMatch] {
        guard let content, let pattern = TextSearch.pattern(query) else { return [] }
        return await Task.detached {
            var found: [TextMatch] = []
            for section in content.sections.indices where found.count < 200 {
                guard let html = try? content.html(of: section) else { continue }
                found += TextSearch.find(section, TextSearch.text(of: html), pattern, limit: 200 - found.count)
            }
            return found
        }.value
    }

    func show(_ place: TextProgress.Place, anchor: String? = nil, found: TextMatch? = nil) {
        guard let content, content.sections.indices.contains(place.section) else { return }
        stopSpeaking()
        self.place = place
        do {
            let body = try content.html(of: place.section)
            let html = ReaderPage.html(body: body, style: style.css, fraction: place.fraction, anchor: anchor, found: found, hasNext: hasNext)
            Task { minutes = await Task.detached { TextSearch.minutesToRead(TextSearch.text(of: body)) }.value }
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
            + threads.filter { !$0.isResolved }.compactMap { thread in
                guard let spot = thread.anchor?.text, spot.section == place.section else { return nil }
                return ["id": "c-\(thread.id)", "start": spot.start, "end": spot.end, "quote": spot.quote, "color": "transparent"]
            }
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
            if action == .comment {
                composing = .init(
                    chapterName: chapter.name, chapterNumber: chapter.number ?? -1, progress: progress.progress(at: .init(section: place.section, fraction: fraction)),
                    text: .init(section: place.section, start: start, end: end, quote: quote)
                )
                return
            }
            let highlight = library.save(Highlight(
                itemId: item.id, chapterId: chapter.id, section: place.section, start: start, end: end,
                progress: progress.progress(at: .init(section: place.section, fraction: fraction)), quote: quote, place: title
            ))
            paintHighlights()
            if action == .note { editing = highlight }
        }
    }

    // MARK: Circle

    var isInCircle: Bool { circle != nil }
    var circleTitle: CirclePage.Title { .init(item) }
    var circleProgress: CircleProgress { circle?.progress(of: circleTitle) ?? CircleProgress() }

    /// What was written in this chapter.
    var threads: [Circle.Thread] {
        guard let circle else { return [] }
        let progress = circleProgress
        return (circle.circle?.threads(of: circleTitle.key) ?? []).filter { thread in
            thread.anchor.map { progress.chapters(at: $0).contains { $0.id == chapter.id } } == true
        }
    }

    func composeOnChapter() { composing = .init(chapterName: chapter.name, chapterNumber: chapter.number ?? -1, progress: 0) }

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
                utterance.rate = Self.rate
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

    private static var rate: Float {
        let times = UserDefaults.standard.object(forKey: "speech_rate") as? Double ?? 1
        // The highest speed can't be followed, so twice as fast is well below it
        let usual = AVSpeechUtteranceDefaultSpeechRate
        return times <= 1 ? usual * Float(times) : usual + (AVSpeechUtteranceMaximumSpeechRate - usual) * 0.3 * Float(times - 1)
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
            if isScrolling { keepScrolling() }
        case "scrollEnd":
            if hasNext { moveForward() } else { isScrolling = false }
        case "tap":
            if isScrolling { toggleScrolling() }
            showsMenu.toggle()
        case "next": moveForward()
        case "highlight":
            if let id = value as? String, id.hasPrefix("c-") {
                thread = String(id.dropFirst(2))
                return
            }
            editing = (value as? String).flatMap(Int64.init).flatMap { id in library.highlights.first { $0.id == id } }
        default: break
        }
    }
}

extension TextReaderModel: WKNavigationDelegate {
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if let path = ReaderPage.path(of: url), let section = content?.sections.firstIndex(where: { $0.path == path }) {
            jump(to: .init(section: section, fraction: 0), anchor: url.fragment?.removingPercentEncoding)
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
    enum Action { case define, highlight, note, comment }

    var comments = false

    var onAction: (Action) -> Void = { _ in }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let comment = UIAction(title: "Comment") { [weak self] _ in self?.onAction(.comment) }
        let menu = UIMenu(options: .displayInline, children: (comments ? [comment] : []) + [
            UIAction(title: "Define") { [weak self] _ in self?.onAction(.define) },
            UIAction(title: "Highlight") { [weak self] _ in self?.onAction(.highlight) },
            UIAction(title: "Add note") { [weak self] _ in self?.onAction(.note) },
        ])
        builder.insertChild(menu, atStartOfMenu: .root)
    }
}
