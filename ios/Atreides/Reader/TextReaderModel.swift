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

/// What the text reader shows of a book, and what happens to it in the page.
@MainActor
final class TextReaderModel: NSObject, ObservableObject {
    @Published private(set) var names: [String] = []
    @Published private(set) var place = TextProgress.Place(section: 0, fraction: 0)
    @Published private(set) var problem: String?
    @Published private(set) var isSpeaking = false
    @Published var showsMenu = true
    @Published var definition: String?
    @Published var editing: Highlight?

    let item: LibraryItem
    let webView: ReaderWebView
    private let library: LibraryStore
    private var book: EpubText?
    private var progress = TextProgress(sectionSizes: [])
    private var style: ReaderStyle
    private var passages: [(start: Int, end: Int)] = []
    private let voice = AVSpeechSynthesizer()

    init(item: LibraryItem, library: LibraryStore, style: ReaderStyle) {
        self.item = item
        self.library = library
        self.style = style
        let images = BookFiles()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(images, forURLScheme: ReaderPage.scheme)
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
        voice.delegate = self

        let url = library.url(of: item)
        Task {
            do {
                let (book, sections) = try await Task.detached {
                    let book = try EpubText(url: url)
                    return (book, book.sections)
                }.value
                self.book = book
                images.book = book
                names = TextContents.names(of: sections.map(\.title))
                progress = TextProgress(sectionSizes: sections.map(\.size))
                show(progress.place(at: item.progress))
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    var total: Int { progress.progress(at: place) }

    func show(_ place: TextProgress.Place, anchor: String? = nil) {
        guard let book, book.sections.indices.contains(place.section) else { return }
        stopSpeaking()
        self.place = place
        do {
            let path = book.sections[place.section].path
            let body = try book.document(at: path).map { try ReaderPage.sanitize($0, path: path) } ?? ""
            let html = ReaderPage.html(
                body: body, style: style.css, fraction: place.fraction, anchor: anchor,
                hasNext: place.section + 1 < book.sections.count
            )
            webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
            webView.loadHTMLString(html, baseURL: URL(string: ReaderPage.base))
            library.setProgress(total, of: item.id)
        } catch {
            problem = error.localizedDescription
        }
    }

    func move(by sections: Int) { show(.init(section: place.section + sections, fraction: 0)) }

    func apply(_ style: ReaderStyle) {
        guard style != self.style else { return }
        self.style = style
        webView.backgroundColor = UIColor(rgb: style.theme.colors.background)
        run("applyStyle(\(json(style.css)))")
    }

    // MARK: Highlights

    func paintHighlights() {
        let shown = library.highlights.filter { $0.itemId == item.id && $0.section == place.section }
        let list = shown.map { ["id": $0.id, "start": $0.start, "end": $0.end, "quote": $0.quote, "color": $0.tint.css] as [String: Any] }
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
            let highlight = library.add(Highlight(
                id: 0, itemId: item.id, section: place.section, start: start, end: end, quote: quote, chapter: names[place.section]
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
        guard isSpeaking, let book, place.section + 1 < book.sections.count else { return stopSpeaking() }
        move(by: 1)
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
            guard let fraction = value as? Double else { return }
            place.fraction = fraction
            library.setProgress(total, of: item.id)
        case "ready":
            paintHighlights()
            if isSpeaking { speakPage() }
        case "tap": showsMenu.toggle()
        case "next": move(by: 1)
        case "highlight": editing = (value as? String).flatMap(Int.init).flatMap { id in library.highlights.first { $0.id == id } }
        default: break
        }
    }
}

extension TextReaderModel: WKNavigationDelegate {
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if let path = ReaderPage.path(of: url), let section = book?.sections.firstIndex(where: { $0.path == path }) {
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

/// Serves images out of the book. Nothing else is reachable for it.
private final class BookFiles: NSObject, WKURLSchemeHandler {
    var book: EpubText?

    func webView(_: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let path = ReaderPage.path(of: url), let data = data(at: path) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        let type = UTTypeName.of(path)
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": type, "Access-Control-Allow-Origin": "*"]
        )
        task.didReceive(response ?? URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_: WKWebView, stop _: WKURLSchemeTask) {}

    private func data(at path: String) -> Data? {
        if path == ReaderPage.fontPath { return Bundle.main.url(forResource: "literata", withExtension: "ttf").flatMap { try? Data(contentsOf: $0) } }
        return book?.data(at: path)
    }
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
        default: "application/octet-stream"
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
