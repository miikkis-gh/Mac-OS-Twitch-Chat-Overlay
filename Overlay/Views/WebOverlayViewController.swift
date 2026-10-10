import AppKit
import WebKit
import Combine

/// Shared base for the chat and alerts overlays: glass background, transparent
/// web view, drag bar, placeholder page and load-failure recovery.
class WebOverlayViewController: NSViewController, WKNavigationDelegate, WKUIDelegate {

    private(set) var backgroundView: NSVisualEffectView!
    private(set) var webView: WKWebView!
    private(set) var dragAreaView: DragAreaView!

    var cancellables = Set<AnyCancellable>()
    let settings = AppSettings.shared

    private var retryWorkItem: DispatchWorkItem?

    private static let dragAreaHeight: CGFloat = 30
    private static let retryDelay: TimeInterval = 15

    // MARK: - Subclass Configuration

    /// Size of the view before the window applies its own frame.
    var initialSize: NSSize { NSSize(width: 400, height: 300) }

    /// The URL this overlay displays, as entered in Settings.
    var urlString: String { "" }

    var placeholderTitle: String { "No URL Set" }
    var placeholderMessage: String { "Open Settings to add a URL" }

    /// CSS injected after every page load.
    var pageCSS: String {
        """
        ::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; }
        * { scrollbar-width: none !important; }
        """
    }

    /// Subclasses subscribe to their settings here. Called after the views exist,
    /// before the first load.
    func setupBindings() {}

    /// Called after each page finishes loading.
    func pageDidFinishLoading() {}

    // MARK: - Lifecycle

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: initialSize))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupBackgroundView()
        setupWebView()
        setupDragArea()
        setupBindings()
        loadContent()
    }

    // MARK: - Setup

    private func setupBackgroundView() {
        backgroundView = NSVisualEffectView(frame: view.bounds)
        backgroundView.autoresizingMask = [.width, .height]
        backgroundView.wantsLayer = true

        // Apple-style glassmorphic effect
        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        backgroundView.appearance = NSAppearance(named: .darkAqua)

        // Rounded corners
        backgroundView.layer?.cornerRadius = 12
        backgroundView.layer?.masksToBounds = true

        view.addSubview(backgroundView)
    }

    private func setupWebView() {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.isElementFullscreenEnabled = false

        // Leave space for drag area at top
        let webViewFrame = NSRect(
            x: 0,
            y: 0,
            width: view.bounds.width,
            height: view.bounds.height - Self.dragAreaHeight
        )

        webView = WKWebView(frame: webViewFrame, configuration: configuration)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self

        // Transparent background
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear

        view.addSubview(webView)
    }

    private func setupDragArea() {
        dragAreaView = DragAreaView(frame: NSRect(
            x: 0,
            y: view.bounds.height - Self.dragAreaHeight,
            width: view.bounds.width,
            height: Self.dragAreaHeight
        ))
        dragAreaView.autoresizingMask = [.width, .minYMargin]
        view.addSubview(dragAreaView)
    }

    /// Keeps the glass background and drag grip in sync with an opacity setting.
    func bindBackgroundOpacity(_ publisher: Published<Double>.Publisher) {
        publisher
            .sink { [weak self] opacity in
                self?.backgroundView.alphaValue = CGFloat(opacity)
                self?.dragAreaView.gripOpacity = CGFloat(opacity)
            }
            .store(in: &cancellables)
    }

    // MARK: - Loading

    func loadContent() {
        cancelRetry()

        if urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showPlaceholder(title: placeholderTitle, message: placeholderMessage)
            return
        }

        guard let url = AppSettings.webURL(from: urlString) else {
            showPlaceholder(title: "Invalid URL", message: "Check the URL in Settings")
            return
        }

        webView.load(URLRequest(url: url))
    }

    private func showPlaceholder(title: String, message: String) {
        let html = """
        <html>
        <head>
            <style>
                body {
                    display: flex;
                    align-items: center;
                    justify-content: center;
                    height: 100vh;
                    margin: 0;
                    font-family: -apple-system, BlinkMacSystemFont, sans-serif;
                    color: rgba(255, 255, 255, 0.6);
                    text-align: center;
                    background: transparent;
                }
                .placeholder {
                    padding: 20px;
                }
                h3 {
                    margin: 0 0 10px 0;
                    font-weight: 500;
                }
                p {
                    margin: 0;
                    font-size: 14px;
                    opacity: 0.7;
                }
            </style>
        </head>
        <body>
            <div class="placeholder">
                <h3>\(Self.escapeHTML(title))</h3>
                <p>\(Self.escapeHTML(message))</p>
            </div>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func scheduleRetry() {
        cancelRetry()
        let workItem = DispatchWorkItem { [weak self] in
            self?.loadContent()
        }
        retryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay, execute: workItem)
    }

    private func cancelRetry() {
        retryWorkItem?.cancel()
        retryWorkItem = nil
    }

    private func handleLoadFailure(_ error: Error) {
        let nsError = error as NSError

        // A newer navigation replaced this one (e.g. a URL was re-applied)
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKit's "Frame load interrupted"
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }

        showPlaceholder(
            title: "Couldn't Load Page",
            message: "\(nsError.localizedDescription) Retrying in \(Int(Self.retryDelay)) seconds…"
        )
        scheduleRetry()
    }

    // MARK: - Script Injection

    /// Encodes a string as a JavaScript string literal. JSON strings are valid JS.
    static func jsStringLiteral(_ string: String) -> String {
        guard let data = try? JSONEncoder().encode(string),
              let literal = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return literal
    }

    /// Adds or replaces a <style> element with the given id.
    func injectStyle(_ css: String, id: String) {
        let idLiteral = Self.jsStringLiteral(id)
        let js = """
        (function() {
            var style = document.getElementById(\(idLiteral));
            if (!style) {
                style = document.createElement('style');
                style.id = \(idLiteral);
                (document.head || document.documentElement).appendChild(style);
            }
            style.textContent = \(Self.jsStringLiteral(css));
        })();
        """

        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                print("CSS injection error (\(id)): \(error)")
            }
        }
    }

    func removeStyle(id: String) {
        let js = """
        (function() {
            var style = document.getElementById(\(Self.jsStringLiteral(id)));
            if (style) style.remove();
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func escapeHTML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        injectStyle(pageCSS, id: "overlay-page-style")
        pageDidFinishLoading()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // WebKit can kill the page's process during long sessions; reload instead of staying blank
        loadContent()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Clicked links to other sites open in the browser so the overlay keeps its page
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url,
           url.host != webView.url?.host,
           openInBrowser(url) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target="_blank" links (e.g. URLs posted in chat) open in the default browser
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            openInBrowser(url)
        }
        return nil
    }

    @discardableResult
    private func openInBrowser(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}

// MARK: - Drag Area View

class DragAreaView: NSView {

    var gripOpacity: CGFloat = 1.0 {
        didSet {
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override var mouseDownCanMoveWindow: Bool {
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Hide grip when opacity is 0
        guard gripOpacity > 0 else { return }

        // Draw a subtle grip indicator
        NSColor.white.withAlphaComponent(0.3 * gripOpacity).setFill()

        let gripWidth: CGFloat = 36
        let gripHeight: CGFloat = 5
        let gripRect = NSRect(
            x: (bounds.width - gripWidth) / 2,
            y: (bounds.height - gripHeight) / 2,
            width: gripWidth,
            height: gripHeight
        )

        let path = NSBezierPath(roundedRect: gripRect, xRadius: 2.5, yRadius: 2.5)
        path.fill()
    }
}
