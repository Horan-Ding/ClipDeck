import AppKit
import Carbon
import SwiftUI

struct ShortcutBinding: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String
    static let relevant: NSEvent.ModifierFlags = [.command, .shift, .control, .option]
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection(Self.relevant) }
    func matches(_ event: NSEvent) -> Bool { event.keyCode == keyCode && event.modifierFlags.intersection(Self.relevant) == flags }
    var caption: String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") +
        (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key.uppercased()
    }
    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        return value
    }
    var menuShortcut: KeyboardShortcut? {
        var modifiers: SwiftUI.EventModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        let character = keyCode == 49 ? Character(" ") : key.lowercased().first
        guard let character, character.isLetter || character.isNumber || character == " " else { return nil }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }
    static func captured(_ event: NSEvent) -> ShortcutBinding? {
        let flags = event.modifierFlags.intersection(relevant)
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        let names: [UInt16: String] = [123: "←", 124: "→", 125: "↓", 126: "↑", 49: "Space", 36: "↩", 48: "⇥", 51: "⌫"]
        let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        return ShortcutBinding(keyCode: event.keyCode, modifiers: flags.rawValue, key: key)
    }
}

enum ShortcutModifier: String, Codable, CaseIterable {
    case command, shift, control, option
    var flag: NSEvent.ModifierFlags {
        switch self { case .command: .command; case .shift: .shift; case .control: .control; case .option: .option }
    }
    var caption: String {
        switch self { case .command: "Command ⌘"; case .shift: "Shift ⇧"; case .control: "Control ⌃"; case .option: "Option ⌥" }
    }
    var symbol: String {
        switch self { case .command: "⌘"; case .shift: "⇧"; case .control: "⌃"; case .option: "⌥" }
    }
}

struct KeyboardBindings: Codable, Equatable {
    var activate = ShortcutBinding(keyCode: 9, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue, key: "V")
    var stack = ShortcutBinding(keyCode: 8, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue, key: "C")
    var previousBoard = ShortcutBinding(keyCode: 123, modifiers: NSEvent.ModifierFlags.command.rawValue, key: "←")
    var nextBoard = ShortcutBinding(keyCode: 124, modifiers: NSEvent.ModifierFlags.command.rawValue, key: "→")
    var quickModifier: ShortcutModifier = .command
    var plainModifier: ShortcutModifier = .shift
    static let defaults = KeyboardBindings()
    var hasDuplicates: Bool {
        let values = [activate, stack, previousBoard, nextBoard]
        return values.indices.contains { index in values.indices.contains { $0 > index && values[$0].keyCode == values[index].keyCode && values[$0].flags == values[index].flags } }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let binding: ShortcutBinding
    let recording: (Bool) -> Void
    let commit: (ShortcutBinding) -> Bool
    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let button = ShortcutRecorderButton()
        button.bezelStyle = .rounded; button.target = button; button.action = #selector(ShortcutRecorderButton.beginRecording)
        button.recording = recording; button.commit = commit; button.binding = binding
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(L10n.tr("录制快捷键"))
        return button
    }
    func updateNSView(_ button: ShortcutRecorderButton, context: Context) {
        button.binding = binding
        button.setAccessibilityValue(binding.caption)
        if !button.listening { button.title = binding.caption }
    }
}

final class ShortcutRecorderButton: NSButton {
    var binding = KeyboardBindings.defaults.activate
    var listening = false
    var recording: (Bool) -> Void = { _ in }
    var commit: (ShortcutBinding) -> Bool = { _ in false }
    override var acceptsFirstResponder: Bool { true }
    @objc func beginRecording() {
        listening = true; title = L10n.tr("按下快捷键…"); recording(true)
        window?.makeFirstResponder(self)
    }
    private func finish() { listening = false; title = binding.caption; recording(false) }
    override func keyDown(with event: NSEvent) {
        guard listening else { super.keyDown(with: event); return }
        if event.keyCode == 53 { finish(); return }
        guard let shortcut = ShortcutBinding.captured(event) else { title = L10n.tr("请加入 ⌘ / ⌃ / ⌥"); return }
        guard commit(shortcut) else { title = L10n.tr("快捷键重复，请重试"); return }
        binding = shortcut; finish()
    }
    override func resignFirstResponder() -> Bool {
        if listening { finish() }
        return super.resignFirstResponder()
    }
}
