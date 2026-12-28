import AppKit
import Carbon.HIToolbox
import DeskBoxCore

extension CreateShortcut {
    static let allowedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.allowedModifiers)
        let letter = (event.charactersIgnoringModifiers ?? "").uppercased()
        self.init(code: event.keyCode, modifiers: flags.rawValue, key: letter)
    }

    func validate() throws {
        guard code < 128, key.utf8.count == 1, let byte = key.utf8.first,
            (65...90).contains(byte) || (48...57).contains(byte),
            !flags.intersection([.command, .control, .option]).isEmpty
        else { throw BoxError("用 ⌘、⌥ 或 ⌃ 搭配字母或数字，Esc 取消。") }
        guard !(flags == .command && (code == kVK_ANSI_N || key == "N"))
        else { throw BoxError("⌘N 留给 Finder，请换一个组合。") }
    }

    var flags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers).intersection(Self.allowedModifiers)
    }

    var display: String {
        var prefix = ""
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }
        return prefix + key
    }

    var carbonFlags: UInt32 {
        var result = 0
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.shift) { result |= shiftKey }
        if flags.contains(.command) { result |= cmdKey }
        return UInt32(result)
    }
}

/// Register only the chosen combination, without monitoring other apps' keyboard events.
@MainActor
final class NewBoxHotKey {
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var serial: UInt32 = 0
    private var held = false
    private let activate: () -> Void
    private(set) var current: CreateShortcut?

    init(activate: @escaping () -> Void) { self.activate = activate }

    private func startHandler() throws {
        guard handler == nil else { return }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4442_584E
                else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<NewBoxHotKey>.fromOpaque(context).takeUnretainedValue()
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let serial = id.id
                return MainActor.assumeIsolated {
                    guard serial == owner.serial, owner.hotKey != nil else {
                        return OSStatus(eventNotHandledErr)
                    }
                    let shouldFire = pressed && !owner.held
                    owner.held = pressed
                    if shouldFire { owner.activate() }
                    return noErr
                }
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw BoxError("无法监听快捷键，请重试。") }
    }

    func change(to shortcut: CreateShortcut?) throws {
        guard shortcut != current else { return }
        guard let shortcut else {
            stop()
            return
        }
        try startHandler()
        var candidate: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4442_584E, id: serial &+ 1)
        let status = RegisterEventHotKey(
            UInt32(shortcut.code), shortcut.carbonFlags, id,
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &candidate)
        guard status == noErr, let candidate else {
            if hotKey == nil { stop() }
            throw BoxError("该组合已被占用或不可用，请换一个。")
        }
        // Keep the previous registration if acquiring the new shortcut fails.
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = candidate
        current = shortcut
        serial = id.id
        held = false
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        current = nil
        held = false
    }
}
