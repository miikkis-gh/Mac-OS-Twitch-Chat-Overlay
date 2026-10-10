import AppKit
import SwiftUI
import Combine

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    /// With the SwiftUI app lifecycle, NSApp.delegate is SwiftUI's own object rather
    /// than this class, so other code reaches the app delegate through this instead.
    private(set) static weak var shared: AppDelegate?

    static let defaultChatSize = NSSize(width: 400, height: 600)
    static let defaultAlertsSize = NSSize(width: 400, height: 300)

    var overlayWindow: OverlayWindow?
    var overlayViewController: OverlayViewController?
    var alertsWindow: AlertsWindow?
    var alertsViewController: AlertsViewController?
    var statusBarMenu: StatusBarMenu?
    var settingsWindow: NSWindow?
    var hotkeyManager: HotkeyManager?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        setupOverlayWindow()
        setupAlertsWindow()
        setupClickThrough()
        setupStatusBarMenu()
        setupHotkeyManager()
        setupMainMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveWindowFrame()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    // MARK: - Setup

    private func setupOverlayWindow() {
        // Read the saved frame before creating the window, since the window saves its frame as it changes
        let savedFrame = reachableFrame(AppSettings.shared.windowFrame)

        overlayWindow = OverlayWindow(contentRect: savedFrame ?? NSRect(origin: .zero, size: Self.defaultChatSize))
        overlayViewController = OverlayViewController()
        overlayWindow?.contentViewController = overlayViewController

        // Center on first launch, or if the saved position is on a disconnected display
        if savedFrame == nil {
            overlayWindow?.center()
        }

        overlayWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func setupAlertsWindow() {
        let savedFrame = reachableFrame(AppSettings.shared.alertsWindowFrame)

        alertsWindow = AlertsWindow(contentRect: savedFrame ?? NSRect(origin: .zero, size: Self.defaultAlertsSize))
        alertsViewController = AlertsViewController()
        alertsWindow?.contentViewController = alertsViewController

        if savedFrame == nil {
            alertsWindow?.center()
        }

        // Don't show alerts window by default - user toggles it on
    }

    /// Returns the frame if its drag bar is on a connected screen, so the window can still be grabbed.
    private func reachableFrame(_ frame: NSRect?) -> NSRect? {
        guard let frame = frame else { return nil }
        let dragBar = NSRect(x: frame.minX, y: frame.maxY - 30, width: frame.width, height: 30)
        let isReachable = NSScreen.screens.contains { screen in
            let overlap = screen.frame.intersection(dragBar)
            return overlap.width >= 40 && overlap.height >= 10
        }
        return isReachable ? frame : nil
    }

    private func setupClickThrough() {
        // The hotkey, the menu bar item and the Settings toggle all change this one setting
        AppSettings.shared.$clickThroughEnabled
            .sink { [weak self] enabled in
                self?.overlayWindow?.ignoresMouseEvents = enabled
                self?.alertsWindow?.ignoresMouseEvents = enabled
            }
            .store(in: &cancellables)
    }

    func toggleAlertsWindow() {
        if let window = alertsWindow {
            if window.isVisible {
                window.orderOut(nil)
            } else {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func setupStatusBarMenu() {
        statusBarMenu = StatusBarMenu(
            toggleOverlayAction: { [weak self] in
                self?.toggleOverlay()
            },
            toggleAlertsAction: { [weak self] in
                self?.toggleAlertsWindow()
            },
            toggleClickThroughAction: { [weak self] in
                self?.toggleClickThrough()
            },
            openSettingsAction: { [weak self] in
                self?.openSettings()
            },
            quitAction: {
                NSApplication.shared.terminate(nil)
            }
        )
    }

    private func setupHotkeyManager() {
        let settings = AppSettings.shared

        hotkeyManager = HotkeyManager(
            toggleAction: { [weak self] in
                self?.toggleClickThrough()
            },
            keyCode: settings.hotkeyKeyCode,
            modifiers: settings.hotkeyModifiers
        )

        // Subscribe to hotkey setting changes
        Publishers.CombineLatest(settings.$hotkeyKeyCode, settings.$hotkeyModifiers)
            .dropFirst() // Skip initial value
            .receive(on: DispatchQueue.main)
            .sink { [weak self] keyCode, modifiers in
                self?.hotkeyManager?.updateHotkey(keyCode: keyCode, modifiers: modifiers)
            }
            .store(in: &cancellables)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About Overlay", action: #selector(showAboutPanel), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettingsFromMenu), keyEquivalent: ","))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Overlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu - explicitly set nil target for responder chain routing
        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")

        let undoItem = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        undoItem.target = nil
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.target = nil
        editMenu.addItem(redoItem)

        editMenu.addItem(NSMenuItem.separator())

        let cutItem = NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        cutItem.target = nil
        editMenu.addItem(cutItem)

        let copyItem = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        copyItem.target = nil
        editMenu.addItem(copyItem)

        let pasteItem = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        pasteItem.target = nil
        editMenu.addItem(pasteItem)

        editMenu.addItem(NSMenuItem.separator())

        let selectAllItem = NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        selectAllItem.target = nil
        editMenu.addItem(selectAllItem)

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Show Overlay", action: #selector(showOverlayFromMenu), keyEquivalent: ""))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApplication.shared.mainMenu = mainMenu
    }

    // MARK: - Actions

    func toggleOverlay() {
        if let window = overlayWindow {
            if window.isVisible {
                window.orderOut(nil)
            } else {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func toggleClickThrough() {
        // Both windows follow the setting (see setupClickThrough)
        AppSettings.shared.clickThroughEnabled.toggle()
    }

    func resetChatWindowPosition() {
        resetPosition(of: overlayWindow, size: Self.defaultChatSize)
    }

    func resetAlertsWindowPosition() {
        resetPosition(of: alertsWindow, size: Self.defaultAlertsSize)
    }

    /// Centers the window on the main screen with the given size.
    private func resetPosition(of window: NSWindow?, size: NSSize) {
        guard let window = window else { return }
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.midY - size.height / 2
        )
        window.setFrame(NSRect(origin: origin, size: size), display: true, animate: true)
    }

    func openSettings() {
        // Temporarily lower overlays so settings can receive input
        overlayWindow?.level = .normal
        alertsWindow?.level = .normal
        NSApplication.shared.activate(ignoringOtherApps: true)

        // Reuse the open window rather than stacking a second one
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let settingsView = SettingsView()
        let hostingController = NSHostingController(rootView: settingsView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "Settings"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 400, height: 560))
        window.minSize = NSSize(width: 400, height: 170)
        window.maxSize = NSSize(width: 400, height: 900)
        // settingsWindow owns the window; AppKit releasing it on close as well would over-release it
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        settingsWindow = window

        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showAboutPanel() {
        let credits = NSMutableAttributedString()

        // Description
        let description = NSAttributedString(
            string: "Live Stream Chat Overlay for macOS\n\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        credits.append(description)

        // GitHub link
        let linkText = NSAttributedString(
            string: "GitHub Repository",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .link: URL(string: "https://github.com/miikkis-gh/Mac-OS-Twitch-Chat-Overlay")!,
                .foregroundColor: NSColor.linkColor
            ]
        )
        credits.append(linkText)

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .credits: credits
        ])
    }

    @objc private func openSettingsFromMenu() {
        openSettings()
    }

    @objc private func showOverlayFromMenu() {
        overlayWindow?.makeKeyAndOrderFront(nil)
    }

    private func saveWindowFrame() {
        if let frame = overlayWindow?.frame {
            AppSettings.shared.windowFrame = frame
        }
        if let frame = alertsWindow?.frame {
            AppSettings.shared.alertsWindowFrame = frame
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow == settingsWindow {
            // Restore overlays to floating level
            overlayWindow?.level = .floating
            alertsWindow?.level = .floating
            // Clear reference so a new window is created next time
            settingsWindow = nil
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender == settingsWindow else { return frameSize }

        // Snap points for different sections (measured from actual layout)
        let snapHeights: [CGFloat] = [
            170,  // URL section only
            380,  // + Appearance section
            480,  // + Click-Through section
            560,  // + Chat Window section
            750,  // + Alerts section
            900   // + Advanced Options section (expanded)
        ]

        let snapThreshold: CGFloat = 25

        var newSize = frameSize

        // Find nearest snap point
        for snapHeight in snapHeights {
            if abs(frameSize.height - snapHeight) < snapThreshold {
                newSize.height = snapHeight
                break
            }
        }

        return newSize
    }
}
