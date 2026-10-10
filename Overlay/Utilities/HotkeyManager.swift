import AppKit
import Carbon.HIToolbox

class HotkeyManager {
    /// Modifiers that make up a hotkey. Caps Lock, Fn and numeric-pad flags are ignored.
    static let modifierMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    /// A hotkey needs at least one of these, otherwise it would swallow ordinary typing system-wide.
    static let requiredModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    /// Ctrl+§ on ISO keyboards. ANSI/JIS keyboards have no § key, so they get the key
    /// in the same position (`) instead.
    static var defaultKeyCode: UInt16 {
        let layoutType = KBGetLayoutType(Int16(LMGetKbdType()))
        return layoutType == UInt32(kKeyboardISO) ? UInt16(kVK_ISO_Section) : UInt16(kVK_ANSI_Grave)
    }

    static let defaultModifiers: UInt = NSEvent.ModifierFlags.control.rawValue

    static func isValidHotkey(modifiers: UInt) -> Bool {
        return !NSEvent.ModifierFlags(rawValue: modifiers).intersection(requiredModifiers).isEmpty
    }

    private let toggleAction: () -> Void
    private var localMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private static var sharedInstance: HotkeyManager?

    private var currentKeyCode: UInt16
    private var currentModifiers: UInt

    init(toggleAction: @escaping () -> Void, keyCode: UInt16, modifiers: UInt) {
        self.toggleAction = toggleAction
        self.currentKeyCode = keyCode
        self.currentModifiers = modifiers
        HotkeyManager.sharedInstance = self
        setupLocalMonitor()
        setupGlobalHotkey()
    }

    deinit {
        removeMonitors()
    }

    func updateHotkey(keyCode: UInt16, modifiers: UInt) {
        currentKeyCode = keyCode
        currentModifiers = modifiers
        registerHotkey()
    }

    private func setupLocalMonitor() {
        // Local monitor for when app is in foreground
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.isHotkeyPressed(event) == true {
                self?.toggleAction()
                return nil // Consume the event
            }
            return event
        }
    }

    private func setupGlobalHotkey() {
        // Use Carbon API for reliable global hotkey
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        // Install event handler
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                HotkeyManager.sharedInstance?.toggleAction()
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )

        registerHotkey()
    }

    /// Registers the current key combination, replacing any previous registration.
    private func registerHotkey() {
        if let hotKeyRef = hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4F564C59), id: 1) // "OVLY"
        let carbonMods = carbonModifiers(from: NSEvent.ModifierFlags(rawValue: currentModifiers))

        let status = RegisterEventHotKey(
            UInt32(currentKeyCode),
            carbonMods,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if status != noErr {
            print("Failed to register hotkey (keyCode \(currentKeyCode), modifiers \(currentModifiers)): OSStatus \(status)")
        }
    }

    private func removeMonitors() {
        if let localMonitor = localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let hotKeyRef = hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
    }

    private func isHotkeyPressed(_ event: NSEvent) -> Bool {
        // Compare only real modifiers so Caps Lock or Fn don't break the match
        let flags = event.modifierFlags.intersection(HotkeyManager.modifierMask)
        let requiredFlags = NSEvent.ModifierFlags(rawValue: currentModifiers).intersection(HotkeyManager.modifierMask)

        return event.keyCode == currentKeyCode && flags == requiredFlags
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbonMods: UInt32 = 0

        if flags.contains(.control) {
            carbonMods |= UInt32(controlKey)
        }
        if flags.contains(.option) {
            carbonMods |= UInt32(optionKey)
        }
        if flags.contains(.shift) {
            carbonMods |= UInt32(shiftKey)
        }
        if flags.contains(.command) {
            carbonMods |= UInt32(cmdKey)
        }

        return carbonMods
    }
}
