import SwiftUI

struct ShortcutPreferencesView: View {
    @Bindable var controller: AppController
    var body: some View {
        Form {
            Section("快捷键") {
                shortcut("显示／收起（仅复制）", keyPath: \.activate)
                shortcut("粘贴栈", keyPath: \.stack)
                shortcut("上一个分类", keyPath: \.previousBoard)
                shortcut("下一个分类", keyPath: \.nextBoard)
            }
            Section("修饰键") {
                Picker("快速复制", selection: modifierBinding(\.quickModifier)) {
                    ForEach(ShortcutModifier.allCases, id: \.rawValue) { Text($0.caption).tag($0) }
                }
                Picker("纯文本模式", selection: modifierBinding(\.plainModifier)) {
                    ForEach(ShortcutModifier.allCases, id: \.rawValue) { Text($0.caption).tag($0) }
                }
                Text("快速复制修饰键配合 1–9 使用；纯文本修饰键配合回车或快速复制使用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("恢复默认快捷键") { _ = controller.configureBindings(.defaults) }
        }.formStyle(.grouped)
    }
    private func shortcut(_ title: String, keyPath: WritableKeyPath<KeyboardBindings, ShortcutBinding>) -> some View {
        LabeledContent(title) {
            ShortcutRecorder(binding: controller.bindings[keyPath: keyPath], recording: controller.setRecordingShortcut) { shortcut in
                var bindings = controller.bindings; bindings[keyPath: keyPath] = shortcut
                return controller.configureBindings(bindings)
            }.frame(width: 160, height: 28).accessibilityElement(children: .contain)
        }.accessibilityElement(children: .contain)
    }
    private func modifierBinding(_ keyPath: WritableKeyPath<KeyboardBindings, ShortcutModifier>) -> Binding<ShortcutModifier> {
        Binding(get: { controller.bindings[keyPath: keyPath] }, set: { modifier in
            var bindings = controller.bindings; bindings[keyPath: keyPath] = modifier
            _ = controller.configureBindings(bindings)
        })
    }
}
