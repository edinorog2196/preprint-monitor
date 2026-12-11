import AppKit
import MonitorCore
import SwiftUI
import WebKit

struct AbstractText: View {
    let text: String
    var titleSize: Double? = nil
    @Environment(\.desk) private var desk
    @State private var height = 0.0
    @State private var failed = false

    private var needsMarkup: Bool {
        let markers: Set<Character> = ["$", "\\", "*", "_", "`", "[", "<", "~", "#", ">"]
        if text.contains(where: markers.contains) { return true }
        return text.range(of: #"(?m)^\s{0,3}(?:[-+] |\d+[.)] |---\s*$|    \S)"#, options: .regularExpression) != nil
    }

    var body: some View {
        if !failed, needsMarkup, let template = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Abstract") {
            AbstractWebView(text: text, titleSize: titleSize, desk: desk, template: template, height: $height, failed: $failed)
                .frame(height: max(titleSize.map { $0 * desk.preferences.scale * 1.24 } ?? 20, height))
        } else {
            let paragraphs = text.components(separatedBy: "\n\n").map(collapse).joined(separator: "\n\n")
            if let titleSize {
                PaperTitle(text: text, size: titleSize)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(failed ? text : paragraphs)
                    .font(desk.body()).lineSpacing(4).foregroundStyle(desk.ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }
}

private final class AbstractSurface: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

private struct AbstractWebView: NSViewRepresentable {
    let text: String
    let titleSize: Double?
    let desk: Desk
    let template: URL
    @Binding var height: Double
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "abstractHeight")
        let view = AbstractSurface(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        context.coordinator.template = template
        view.underPageBackgroundColor = NSColor(desk.paper)
        view.loadFileURL(template, allowingReadAccessTo: template.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        view.underPageBackgroundColor = NSColor(desk.paper)
        let coordinator = context.coordinator
        coordinator.template = template
        coordinator.size = $height
        coordinator.failed = $failed
        let input = Content(text: text, font: titleSize == nil ? desk.abstractFontFamily : desk.titleFontFamily,
                            size: (titleSize ?? 13) * desk.preferences.scale, title: titleSize != nil,
                            dark: desk.dark, foreground: css(desk.ink), background: css(desk.paper), accent: css(desk.accent))
        if coordinator.content != input {
            coordinator.content = input
            coordinator.render(in: view)
        }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "abstractHeight")
        view.navigationDelegate = nil
        view.stopLoading()
    }

    private func css(_ color: Color) -> String {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return "inherit" }
        return String(format: "#%02x%02x%02x", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }

    struct Content: Equatable {
        let text: String
        let font: String
        let size: Double
        let title: Bool
        let dark: Bool
        let foreground: String
        let background: String
        let accent: String

        var style: [String: Any] {
            ["font": font, "size": size, "title": title, "dark": dark, "foreground": foreground,
             "background": background, "accent": accent]
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var template: URL?
        var size: Binding<Double>?
        var failed: Binding<Bool>?
        var content: Content?
        private var ready = false
        private var revision = 0

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if url.isFileURL,
               url.standardizedFileURL == template?.standardizedFileURL,
               action.targetFrame?.isMainFrame == true {
                decisionHandler(.allow)
            } else {
                if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
            }
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(in: view)
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            failed?.wrappedValue = true
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            failed?.wrappedValue = true
        }

        func render(in view: WKWebView) {
            guard ready, let content else { return }
            revision += 1
            let current = revision
            view.callAsyncJavaScript("return window.renderAbstract(source, style, revision);",
                                    arguments: ["source": content.text, "style": content.style, "revision": current],
                                    in: nil, in: .page) { [weak self] result in
                guard let self, self.revision == current else { return }
                switch result {
                case .success(let value):
                    if let height = value as? Double { self.updateHeight(height) }
                case .failure:
                    self.failed?.wrappedValue = true
                }
            }
        }

        func userContentController(_ contentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  let body = message.body as? [String: NSNumber],
                  body["revision"]?.intValue == revision,
                  let height = body["height"]?.doubleValue else { return }
            updateHeight(height)
        }

        private func updateHeight(_ height: Double) {
            guard height.isFinite, height > 0 else { return }
            let bounded = min(height, 18_000) + 2
            if size?.wrappedValue != bounded { size?.wrappedValue = bounded }
        }
    }
}
