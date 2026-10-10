import AppKit
import WebKit
import Combine

class OverlayViewController: WebOverlayViewController {

    private static let minimalStyleID = "overlay-minimal-style"

    override var initialSize: NSSize { NSSize(width: 400, height: 600) }
    override var urlString: String { settings.twitchChatURL }
    override var placeholderTitle: String { "No Chat URL Set" }
    override var placeholderMessage: String { "Open Settings to add your Twitch chat URL" }

    // MARK: - Setup

    override func setupBindings() {
        bindBackgroundOpacity(settings.$backgroundOpacity)

        settings.$contentOpacity
            .sink { [weak self] opacity in
                self?.webView.alphaValue = CGFloat(opacity)
            }
            .store(in: &cancellables)

        // @Published emits its current value on subscribe; viewDidLoad already does
        // the first load, so only react to changes (dropFirst).
        settings.$twitchChatURL
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadContent()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(settings.$minimalChatStyle, settings.$chatTextSize, settings.$chatFontFamily)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyMinimalStyle()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$alertKeywords, settings.$alertHighlightColor)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyKeywordHighlighting()
            }
            .store(in: &cancellables)
    }

    override func pageDidFinishLoading() {
        // Inject CSS after page loads if minimal style is enabled
        if settings.minimalChatStyle {
            // Wait a bit for Twitch to fully render
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.applyMinimalStyle()
            }
        }

        // Inject keyword highlighting with delay for Twitch to fully render
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.applyKeywordHighlighting()
        }
    }

    // MARK: - Minimal Style

    private func applyMinimalStyle() {
        if settings.minimalChatStyle {
            injectStyle(minimalCSS(), id: Self.minimalStyleID)
        } else {
            // The minimal style is a single <style> element, so removing it restores
            // Twitch's UI without reloading (and losing) the chat
            removeStyle(id: Self.minimalStyleID)
        }
    }

    private func minimalCSS() -> String {
        let fontSize = settings.chatTextSize.fontSize
        let fontFamily: String
        if settings.chatFontFamily == "System" {
            fontFamily = "-apple-system, BlinkMacSystemFont, sans-serif"
        } else {
            let escapedName = settings.chatFontFamily
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            fontFamily = "'\(escapedName)', -apple-system, sans-serif"
        }

        return """
        /* Hide everything except chat messages */
        .stream-chat-header,
        .chat-input,
        .chat-input__buttons-container,
        .chat-room__content > div:first-child,
        [data-test-selector="chat-input"],
        [data-a-target="chat-input"],
        .chat-input-tray,
        .chat-wysiwyg-input__editor,
        .chat-settings,
        .community-points-summary,
        [class*="channel-leaderboard"],
        [class*="community-highlight"],
        [class*="predictions"],
        [class*="poll"],
        button,
        input {
            display: none !important;
        }

        /* Transparent background */
        body,
        html,
        .twilight-root,
        .tw-root--theme-dark,
        [class*="chat-room"],
        [class*="chat-shell"],
        .chat-scrollable-area__message-container,
        .simplebar-scroll-content,
        .simplebar-content,
        [data-a-target="chat-scroller"] {
            background: transparent !important;
            background-color: transparent !important;
        }

        /* Style messages */
        .chat-line__message {
            padding: 4px 8px !important;
            margin: 2px 0 !important;
            background: transparent !important;
            font-size: \(fontSize)px !important;
            font-family: \(fontFamily) !important;
        }

        /* Username styling */
        .chat-author__display-name,
        [data-a-target="chat-message-username"] {
            font-weight: 600 !important;
            font-size: \(fontSize)px !important;
            font-family: \(fontFamily) !important;
        }

        /* Message text */
        .text-fragment,
        [data-a-target="chat-message-text"] {
            color: white !important;
            font-size: \(fontSize)px !important;
            font-family: \(fontFamily) !important;
        }

        /* Hide scrollbar */
        ::-webkit-scrollbar {
            display: none !important;
        }

        /* Remove borders and shadows */
        * {
            border: none !important;
            box-shadow: none !important;
        }
        """
    }

    // MARK: - Keyword Highlighting

    private func applyKeywordHighlighting() {
        guard let keywordsData = try? JSONEncoder().encode(settings.alertKeywords),
              let keywordsJSON = String(data: keywordsData, encoding: .utf8) else {
            return
        }
        let colorLiteral = Self.jsStringLiteral(settings.alertHighlightColor)

        // Runs directly in the page. The observer is kept on `window` so a re-run
        // (keywords or color changed) disconnects the old one and re-evaluates
        // existing messages, clearing highlights that no longer match.
        let js = """
        (function() {
            var keywords = \(keywordsJSON).map(function(k) { return k.toLowerCase(); });
            var color = \(colorLiteral);

            var previous = window.__overlayKeywordHighlight;
            if (previous) {
                if (previous.observer) previous.observer.disconnect();
                if (previous.timer) clearTimeout(previous.timer);
            }
            var state = window.__overlayKeywordHighlight = { observer: null, timer: null };

            var MESSAGE = '.chat-line__message';
            // @mentions render as mention fragments, separate from plain text fragments
            var FRAGMENTS = '.text-fragment, .mention-fragment, [data-a-target="chat-message-text"], [data-a-target="chat-message-mention"]';

            function apply(message) {
                var text = '';
                message.querySelectorAll(FRAGMENTS).forEach(function(fragment) {
                    text += ' ' + fragment.textContent;
                });
                text = text.toLowerCase();

                var matches = keywords.some(function(keyword) {
                    return text.indexOf(keyword) !== -1;
                });

                if (matches) {
                    // !important so the minimal style's transparent background doesn't hide it
                    message.style.setProperty('background-color', color + '40', 'important');
                    message.style.setProperty('border-radius', '4px', 'important');
                    message.setAttribute('data-overlay-highlight', '');
                } else if (message.hasAttribute('data-overlay-highlight')) {
                    message.style.removeProperty('background-color');
                    message.style.removeProperty('border-radius');
                    message.removeAttribute('data-overlay-highlight');
                }
            }

            function processNode(node) {
                if (node.nodeType !== Node.ELEMENT_NODE) return;
                var owner = node.closest(MESSAGE);
                if (owner) {
                    apply(owner);
                    return;
                }
                node.querySelectorAll(MESSAGE).forEach(apply);
            }

            document.querySelectorAll(MESSAGE).forEach(apply);
            if (keywords.length === 0) return;

            // Twitch may still be rendering; keep looking for the chat for a while
            var attempts = 0;
            function attach() {
                var chatContainer = document.querySelector('[data-a-target="chat-scroller"]') ||
                                    document.querySelector('.chat-scrollable-area__message-container') ||
                                    document.querySelector('.simplebar-content');
                if (!chatContainer) {
                    attempts += 1;
                    if (attempts < 20) state.timer = setTimeout(attach, 1000);
                    return;
                }

                state.observer = new MutationObserver(function(mutations) {
                    mutations.forEach(function(mutation) {
                        mutation.addedNodes.forEach(processNode);
                    });
                });
                state.observer.observe(chatContainer, { childList: true, subtree: true });
                chatContainer.querySelectorAll(MESSAGE).forEach(apply);
            }
            attach();
        })();
        """

        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                print("Keyword highlight script error: \(error)")
            }
        }
    }
}
