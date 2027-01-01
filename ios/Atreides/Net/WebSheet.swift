import SwiftUI
import WebKit

struct WebPageLink: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
}

/// A site inside the app. What it stores there is used for the app's own requests too.
struct WebSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var title = ""
    let link: WebPageLink
    var onClose: () -> Void = {}

    var body: some View {
        NavigationStack {
            Browser(url: link.url, title: $title)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            Task {
                                await Self.shareCookies()
                                dismiss()
                                onClose()
                            }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { openURL(link.url) } label: { Image(systemName: "safari") }.accessibilityLabel("Open in Safari")
                    }
                }
        }
        .tint(Palette.primary)
    }

    static func shareCookies() async {
        for cookie in await WKWebsiteDataStore.default().httpCookieStore.allCookies() { HTTPCookieStorage.shared.setCookie(cookie) }
    }
}

private struct Browser: UIViewRepresentable {
    let url: URL
    @Binding var title: String

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.customUserAgent = Web.userAgent
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_: WKWebView, context _: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(title: $title) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let title: Binding<String>
        init(title: Binding<String>) { self.title = title }
        func webView(_ view: WKWebView, didFinish _: WKNavigation!) { title.wrappedValue = view.title ?? "" }
    }
}
