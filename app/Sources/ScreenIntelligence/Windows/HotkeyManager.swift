import AppKit
import Carbon
import Foundation

struct HotkeyShortcut: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier flags (controlKey, optionKey, cmdKey, shiftKey)

    static let defaultSummon = HotkeyShortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey)
    )

    var keycaps: [String] {
        var caps: [String] = []
        if modifiers & UInt32(controlKey) != 0 { caps.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { caps.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { caps.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { caps.append("⌘") }
        caps.append(Self.keyName(for: keyCode))
        return caps
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    static func keyName(for keyCode: UInt32) -> String {
        let named = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Escape: "Esc"]
        if let name = named[Int(keyCode)] { return name }
        // ask the keyboard layout what the key prints, so other layouts read right too
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(keyCode)" }
        let layout = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        layout.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        return length > 0 ? String(utf16CodeUnits: chars, count: length).uppercased() : "Key \(keyCode)"
    }
}

@MainActor
final class HotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var globalEscMonitor: Any?
    private var localEscMonitor: Any?

    var onSummonToggle: (() -> Void)?
    var onEscape: (() -> Bool)? // returns true if Escape was consumed
    var onKey: ((NSEvent) -> Bool)? // any other key while the panel has the keyboard; true if consumed

    private static let hotKeySignature: OSType = 0x53494E54 // "SINT"
    private static let hotKeyID: UInt32 = 1

    func start(shortcut: HotkeyShortcut) {
        installCarbonHandlerIfNeeded()
        register(shortcut: shortcut)
        installEscapeMonitors()
    }

    func register(shortcut: HotkeyShortcut) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        }
    }

    func stop() {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        if let g = globalEscMonitor {
            NSEvent.removeMonitor(g)
            globalEscMonitor = nil
        }
        if let l = localEscMonitor {
            NSEvent.removeMonitor(l)
            localEscMonitor = nil
        }
    }

    private func installCarbonHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return noErr }
            var hkID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard err == noErr, hkID.signature == HotkeyManager.hotKeySignature else {
                return noErr
            }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                manager.onSummonToggle?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }

    private func installEscapeMonitors() {
        if globalEscMonitor == nil {
            globalEscMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(kVK_Escape) else { return }
                Task { @MainActor in
                    _ = self?.onEscape?()
                }
            }
        }
        if localEscMonitor == nil {
            localEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(kVK_Escape) else { return self?.onKey?(event) == true ? nil : event }
                if let consumed = self?.onEscape?(), consumed {
                    return nil
                }
                return event
            }
        }
    }
}
