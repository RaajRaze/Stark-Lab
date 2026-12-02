import AppKit
import StarkLabCore
import SwiftUI
import WebKit

/// The 3D reactor: a bundled Three.js page in a web view with nothing else in it.
///
/// The page is loaded from the app's own files and can't load anything from the internet (its
/// Content-Security-Policy forbids it, and navigation away is refused here). The app tells it what
/// to do with a few fixed lines of script (`Reactor3DCommand`); the page may only answer "ready"
/// or "unsupported".
struct Reactor3DView: NSViewRepresentable {
    let state: AssistantState
    /// False when the window can't be seen, so the page stops drawing.
    let isActive: Bool
    let voice: VoiceSignal
    let onStatus: @MainActor (Status) -> Void

    enum Status: Equatable {
        case ready
        case unavailable(String)
    }

    func makeCoordinator() -> Coordinator { Coordinator(voice: voice, onStatus: onStatus) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()  // Nothing is kept on disk.
        configuration.userContentController.add(WeakMessageHandler(context.coordinator), name: "starkStatus")

        let webView = QuietWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")  // Transparent, over STARK's own backdrop.
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.attach(webView)

        guard let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Reactor3D") else {
            onStatus(.unavailable("The 3D reactor's files aren't in this copy of the app."))
            return webView
        }
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(state: state, isActive: isActive)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "starkStatus")
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let voice: VoiceSignal
        private let onStatus: @MainActor (Status) -> Void
        private weak var webView: WKWebView?
        private var allowedDirectory: URL?
        private var pageIsReady = false
        private var state: AssistantState = .idle
        private var isActive = true
        private var lastSent: [String: String] = [:]
        private var levelTimer: Timer?
        private var sentLevel = false

        init(voice: VoiceSignal, onStatus: @escaping @MainActor (Status) -> Void) {
            self.voice = voice
            self.onStatus = onStatus
        }

        func attach(_ webView: WKWebView) { self.webView = webView }

        func update(state: AssistantState, isActive: Bool) {
            self.state = state
            self.isActive = isActive
            guard pageIsReady else { return }
            push()
        }

        func stop() {
            levelTimer?.invalidate()
            levelTimer = nil
        }

        /// Sends what changed since last time, and runs the level timer only while there is a voice to follow.
        private func push() {
            send(.state(state), key: "state")
            send(.active(isActive), key: "active")
            let followsVoice = isActive && (state == .listening || state == .speaking)
            if followsVoice, levelTimer == nil {
                levelTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.sendLevel() }
                }
            } else if !followsVoice {
                levelTimer?.invalidate()
                levelTimer = nil
                if sentLevel {
                    send(.level(nil), key: "level")
                    sentLevel = false
                }
            }
        }

        private func sendLevel() {
            guard let level = voice.level() else {
                if sentLevel { send(.level(nil), key: "level"); sentLevel = false }
                return
            }
            sentLevel = true
            send(.level(level), key: "level", always: true)
        }

        /// Runs one fixed script line, skipping it if it would repeat the last one.
        private func send(_ command: Reactor3DCommand, key: String, always: Bool = false) {
            let script = command.script
            guard Reactor3DCommand.isAllowed(script), always || lastSent[key] != script else { return }
            lastSent[key] = script
            webView?.evaluateJavaScript(script, completionHandler: nil)
        }

        // MARK: Messages from the page

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // Only {"type":"status","value":"ready"|"unsupported"} is understood; anything else is ignored.
            guard let body = message.body as? [String: Any], body["type"] as? String == "status",
                  let value = body["value"] as? String else { return }
            switch value {
            case "ready":
                pageIsReady = true
                lastSent.removeAll()
                push()
                onStatus(.ready)
            case "unsupported":
                onStatus(.unavailable("This Mac's graphics couldn't start the 3D view."))
            default:
                break
            }
        }

        // MARK: Keeping the page where it belongs

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            // The page is loaded once from the app's files. Everything else, including links and
            // redirects, is refused.
            let url = navigationAction.request.url
            let isOwnPage = url?.isFileURL == true && url?.lastPathComponent == "index.html"
                && url?.path.contains("/Reactor3D/") == true
            decisionHandler(isOwnPage ? .allow : .cancel)
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil  // No pop-up windows.
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onStatus(.unavailable("The 3D reactor couldn't load: \(error.localizedDescription)"))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onStatus(.unavailable("The 3D reactor couldn't load: \(error.localizedDescription)"))
        }
    }
}

/// A web view that shows no browser menu (reload, inspect and so on) and never takes the app's keys.
private final class QuietWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menu.removeAllItems() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
}

/// Lets the web view's message list hold the handler without keeping the coordinator alive forever.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
