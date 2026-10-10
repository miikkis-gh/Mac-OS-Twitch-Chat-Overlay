import AppKit

/// Same floating window as the chat overlay; only the saved frame differs.
class AlertsWindow: OverlayWindow {

    override func persistFrame(_ frame: NSRect) {
        AppSettings.shared.alertsWindowFrame = frame
    }
}
