import AppKit
import Combine

class AlertsViewController: WebOverlayViewController {

    override var initialSize: NSSize { NSSize(width: 400, height: 300) }
    override var urlString: String { settings.alertsURL }
    override var placeholderTitle: String { "No Alerts URL Set" }
    override var placeholderMessage: String { "Open Settings to add your alerts URL" }

    override var pageCSS: String {
        super.pageCSS + "\nhtml, body { background: transparent !important; }"
    }

    override func setupBindings() {
        bindBackgroundOpacity(settings.$alertsBackgroundOpacity)

        // viewDidLoad does the first load; only react to changes
        settings.$alertsURL
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadContent()
            }
            .store(in: &cancellables)
    }
}
