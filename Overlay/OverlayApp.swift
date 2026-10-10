import SwiftUI

@main
struct OverlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup(id: "hidden") {
            EmptyView()
                .frame(width: 0, height: 0)
                .hidden()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }

    init() {
        // Prevent the default window from showing
        NSWindow.allowsAutomaticWindowTabbing = false
    }
}
