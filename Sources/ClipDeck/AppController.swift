import AppKit
import Carbon
import Observation
import SwiftUI
#if DIRECT_DIST && !APP_STORE
import os
#endif

@MainActor @Observable
final class AppController {
    let store: ClipStore
    let privacy: PrivacyPreferences
    let cloudSync: CloudSyncPreferences
    let commerce: CommerceController
    private(set) var shelfAppearance: ShelfAppearance
    var query = ""
    var filter: ClipFilter = .history
    var selection = ShelfSelection()
    var selectedID: String? { selection.focusedID }
    var searchFocused = false
    var searchScope = SearchScope()
    var showSearchFilters = false
    var quickModifierHeld = false
    var bindings = KeyboardBindings.defaults
    var isSearching: Bool { !query.isEmpty || !searchScope.isEmpty }
    var paused = false
    var recordingStatus: String { !commerce.allowsPaidFeatures ? commerce.statusText : !privacy.allowsRecording ? L10n.tr("未启用记录") : paused ? L10n.tr("已暂停记录") : store.syncStatus }
    var copyScrollRevision: UInt64 = 0
    var lastCopiedClipID: String?
    var toast: String?
    var hotkeyStatus = KeyboardBindings.defaults.activate.caption
    var stackHotkeyStatus = "⌘⇧C"
    let pasteStack = PasteStackState()
    var visibleClips: [Clip] {
        let candidates: [Clip]
        if !isSearching, case .board(let id) = filter { candidates = store.orderedClips(in: id) }
        else { candidates = store.clips }
        return candidates.filter { (isSearching || filter.includes($0)) && searchScope.includes($0) && ContentRules.matches($0, query: query) }
    }
    var sourceApplications: [(id: String, name: String)] {
        let groups = Dictionary(grouping: store.clips.filter { !$0.sourceBundleID.isEmpty }, by: \.sourceBundleID)
        return groups.map { (id: $0.key, name: $0.value.first?.sourceName ?? $0.key) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var sourceDevices: [String] { Set(store.clips.map { $0.deviceName.isEmpty ? L10n.tr("这台 Mac") : $0.deviceName }).sorted() }
    var selectedClip: Clip? { visibleClips.first { $0.id == selectedID } ?? visibleClips.first }
    var selectedClips: [Clip] {
        let result = visibleClips.filter { selection.ids.contains($0.id) }
        return result.isEmpty ? Array(visibleClips.prefix(1)) : result
    }
    var tabs: [ClipFilter] { [.history, .favorites, .images] + store.boards.map { .board($0.id) } }
    @ObservationIgnored private var panel: ShelfPanel?
    @ObservationIgnored private var shelfBackdrop: ShelfBackdropPanel?
    @ObservationIgnored private weak var shelfHosting: ShelfHostingView?
    @ObservationIgnored private var shelfTransition = ShelfTransition()
    @ObservationIgnored private var shelfRestingFrame = NSRect.zero
    @ObservationIgnored private var shelfScreenFrame = NSRect.zero
    @ObservationIgnored private var settingsWindow: NSWindow?
    @ObservationIgnored private var previewWindow: PreviewWindow?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastChangeCount = NSPasteboard.general.changeCount
    @ObservationIgnored private var pendingCopiedClips: [(clips: [Clip], copiedAt: Date)] = []
    @ObservationIgnored private var previousApp: NSRunningApplication?
    #if DIRECT_DIST && !APP_STORE
    @ObservationIgnored private var pendingDirectPaste: Task<Void, Never>?
    private static let directPasteLog = Logger(subsystem: "dev.clipdeck.direct", category: "DirectPaste")
    #endif
    @ObservationIgnored private var workspaceActivationObserver: NSObjectProtocol?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var flagsMonitor: Any?
    @ObservationIgnored private var hotkey: EventHotKeyRef?
    @ObservationIgnored private var hotkeyHandler: EventHandlerRef?
    @ObservationIgnored private var stackHotkey: EventHotKeyRef?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var lastPurge = Date.distantPast
    @ObservationIgnored weak var searchField: NSTextField?
    @ObservationIgnored private var resignObserver: NSObjectProtocol?
    @ObservationIgnored var privacyWindow: NSWindow?
    @ObservationIgnored var recordingNoticeWindow: NSWindow?
    @ObservationIgnored var purchaseWindow: NSWindow?
    @ObservationIgnored var editorWindow: CardEditorWindow?
    @ObservationIgnored var recognitionTask: Task<Void, Never>?
    @ObservationIgnored var stackWindow: PasteStackPanel?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var recordingShortcut = false
    @ObservationIgnored private var librarySettingsObserver: NSObjectProtocol?
    var presentationWindow: NSWindow? { panel?.isVisible == true ? panel : NSApp.keyWindow }

    init(demo: Bool, store suppliedStore: ClipStore? = nil, privacyDefaults: UserDefaults? = .standard,
         commerce suppliedCommerce: CommerceController? = nil) {
        commerce = suppliedCommerce ?? CommerceController(enabled: !demo && CommerceController.applicationEnabled)
        shelfAppearance = demo ? .default : ShelfAppearance.load(from: .standard)
        store = suppliedStore ?? ClipStore(demo: demo)
        privacy = PrivacyPreferences(defaults: demo ? nil : privacyDefaults)
        cloudSync = CloudSyncPreferences(defaults: demo ? nil : privacyDefaults)
        store.paidFeatureAccess = { [weak commerce] in commerce?.allowsPaidFeatures == true }
        commerce.onAccessChange = { [weak self] in
            guard let self else { return }
            self.lastChangeCount = NSPasteboard.general.changeCount
            if !self.commerce.allowsPaidFeatures {
                self.stopStack(); self.pasteStack.clear()
                self.recognitionTask?.cancel(); self.recognitionTask = nil
            } else { self.scheduleRecognition() }
        }
        if let data = UserDefaults.standard.data(forKey: "keyboardBindings"),
           let saved = try? JSONDecoder().decode(KeyboardBindings.self, from: data), !saved.hasDuplicates { bindings = saved }
        librarySettingsObserver = NotificationCenter.default.addObserver(forName: .librarySettingsImported, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.completeLibraryImport() }
        }
    }

    func prepareLibraryImport() {
        flushPendingCopiedClips()
        recognitionTask?.cancel(); recognitionTask = nil
        stopStack(); pasteStack.clear()
        hidePreview(); hideShelf(restoreFocus: false)
    }

    func completeLibraryImport() {
        setShelfAppearance(ShelfAppearance.load(from: .standard), persist: false)
        let saved = UserDefaults.standard.data(forKey: "keyboardBindings").flatMap { try? JSONDecoder().decode(KeyboardBindings.self, from: $0) }
        bindings = saved.flatMap { $0.hasDuplicates ? nil : $0 } ?? .defaults
        if hotkeyHandler != nil { registerHotkey() }
        query = ""; searchScope = SearchScope(); filter = .history
        selection.reset(to: visibleClips.first?.id)
    }

    func start() {
        commerce.start()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        if workspaceActivationObserver == nil {
            workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                MainActor.assumeIsolated { self?.previousApp = app }
            }
        }
        // Demo mode is isolated and never monitors the system clipboard.
        if !store.isDemo {
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pollClipboard() }
            }
        }
        // Keep invocation identical in demo and normal mode. Demo only disables capture/storage.
        registerHotkey()
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.commerce.tick() }
            }
        }
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
            ) { [weak self] _ in Task { @MainActor in self?.dismissAfterDeactivation() } }
        }
        if flagsMonitor == nil {
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self { self.quickModifierHeld = event.modifierFlags.contains(self.bindings.quickModifier.flag) }
                }
                return event
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                if self.recordingShortcut, let recorder = NSApp.keyWindow?.firstResponder as? ShortcutRecorderButton {
                    recorder.keyDown(with: event); return true
                }
                if let preview = self.previewWindow, preview.isKeyWindow {
                    if [49, 53].contains(event.keyCode) { preview.close(); return true }
                    if [123, 124].contains(event.keyCode) { preview.onMove?(event.keyCode == 123 ? -1 : 1); return true }
                }
                guard self.panel?.isKeyWindow == true,
                      self.settingsWindow?.isKeyWindow != true,
                      self.previewWindow?.isKeyWindow != true else { return false }
                if self.shelfTransition.phase == .hiding { return true }
                #if DIRECT_DIST && !APP_STORE
                if self.pendingDirectPaste != nil { return true }
                #endif
                return self.handleKey(event)
            }
            return handled ? nil : event
        }
    }

    private func registerHotkey() {
        guard !recordingShortcut else { return }
        if hotkeyHandler == nil {
          var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
          let context = Unmanaged.passUnretained(self).toOpaque()
          let handlerResult = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID(signature: 0, id: 0)
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<AppController>.fromOpaque(context).takeUnretainedValue()
            let id = pressed.id
            Task { @MainActor in
                controller.diagnostic("global-hotkey-pressed")
                if id == 2 { controller.toggleStack() } else if id == 1 { controller.toggleShelf() }
            }
            return noErr
          }, 1, &spec, context, &hotkeyHandler)
          guard handlerResult == noErr else {
              hotkeyStatus = L10n.fmt("%@ 注册失败 · 请用菜单栏打开", bindings.activate.caption)
              return
          }
        }
        releaseHotkeys()
        let id = EventHotKeyID(signature: 0x434C444B, id: 1)
        let result = RegisterEventHotKey(UInt32(bindings.activate.keyCode), bindings.activate.carbonModifiers, id,
                                        GetApplicationEventTarget(), 0, &hotkey)
        hotkeyStatus = bindings.activate.caption + (result == noErr ? "" : L10n.tr(" 已被占用 · 请用菜单栏打开"))
        diagnostic("hotkey-registration=\(result)")
        let stackResult = RegisterEventHotKey(UInt32(bindings.stack.keyCode), bindings.stack.carbonModifiers, EventHotKeyID(signature: 0x434C444B, id: 2),
                                             GetApplicationEventTarget(), 0, &stackHotkey)
        stackHotkeyStatus = bindings.stack.caption + (stackResult == noErr ? "" : L10n.tr(" 已被占用 · 请用菜单栏打开"))
        diagnostic("stack-hotkey-registration=\(stackResult)")
    }

    private func releaseHotkeys() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let stackHotkey { UnregisterEventHotKey(stackHotkey) }
        hotkey = nil; stackHotkey = nil
    }

    func setRecordingShortcut(_ active: Bool) {
        recordingShortcut = active
        if active { releaseHotkeys() } else { registerHotkey() }
    }

    @discardableResult func configureBindings(_ value: KeyboardBindings) -> Bool {
        guard !value.hasDuplicates else { return false }
        bindings = value
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: "keyboardBindings")
        if hotkeyHandler != nil { registerHotkey() }
        return true
    }

    private func pollClipboard() {
        guard store.ready else { return }
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        captureClipboard(pasteboard, source: NSWorkspace.shared.frontmostApplication)
    }

    func captureClipboard(_ pasteboard: NSPasteboard, source: NSRunningApplication?) {
        guard store.ready, !store.isDemo, privacy.allowsRecording, !paused, commerce.allowsPaidFeatures else { return }
        let excluded = UserDefaults.standard.string(forKey: "excludedBundleIDs") ?? "com.1password.1password\ncom.agilebits.onepassword7\ncom.apple.keychainaccess"
        let excludedIDs = Set(excluded.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init))
        guard !excludedIDs.contains(source?.bundleIdentifier ?? "") else { return }
        if let capture = ClipboardCapture.read(pasteboard, source: source), let id = store.insert(capture) {
            if capture.kind == .image { scheduleRecognition() }
            if pasteStack.isActive, let clip = store.clips.first(where: { $0.id == id }),
               !pasteStack.append(clip, payload: capture.payload) { flash(L10n.tr("粘贴栈已满，新内容仍保存在历史中")) }
        }
        let days = UserDefaults.standard.integer(forKey: "retentionDays")
        if days > 0 && Date.now.timeIntervalSince(lastPurge) > 3_600 {
            lastPurge = .now
            store.purge(olderThan: Date.now.addingTimeInterval(-Double(days) * 86_400))
        }
    }

    func toggleShelf() {
        diagnostic("shelf-toggle")
        if panel?.isVisible == true, shelfTransition.phase != .hiding { hideShelf() }
        else { showShelf() }
    }

    func setShelfDisplayMode(_ mode: ShelfDisplayMode) {
        var appearance = shelfAppearance
        appearance.displayMode = mode
        setShelfAppearance(appearance)
    }

    func setShelfPosition(_ position: ShelfPosition) {
        var appearance = shelfAppearance
        appearance.position = position
        setShelfAppearance(appearance)
    }

    func setShelfGlassStrength(_ value: Double) {
        var appearance = shelfAppearance
        appearance.glassStrength = value
        setShelfAppearance(appearance)
    }

    private func setShelfAppearance(_ appearance: ShelfAppearance, persist: Bool = true) {
        let appearance = appearance.normalized
        guard shelfAppearance != appearance else { return }
        let layoutChanged = shelfAppearance.layoutKey != appearance.layoutKey
        shelfAppearance = appearance
        if let surface = shelfBackdrop?.contentView ?? panel?.contentView { ShelfMaterial.update(surface, strength: appearance.glassStrength) }
        if persist && !store.isDemo { appearance.save(to: .standard) }
        if layoutChanged, panel?.isVisible == true, shelfTransition.phase != .hiding { showShelf(resetSelection: false) }
    }

    private func diagnostic(_ message: String) {
        #if !APP_STORE
        if ProcessInfo.processInfo.arguments.contains("--diagnostics") {
            FileHandle.standardError.write(Data("\(AppBrand.name): \(message)\n".utf8))
        }
        #endif
    }

    func showShelf(resetSelection shouldReset: Bool = true) {
        flushPendingCopiedClips()
        #if DIRECT_DIST && !APP_STORE
        cancelDirectPaste()
        #endif
        commerce.tick()
        store.setSyncPanelVisible(true)
        diagnostic("shelf-show")
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        if shouldReset { query = ""; searchScope = SearchScope(); resetSelection() }
        else { selection.reconcile(with: visibleClips.map(\.id)) }
        showSearchFilters = false
        quickModifierHeld = NSEvent.modifierFlags.contains(bindings.quickModifier.flag)
        focusSearch(false)
        if panel == nil {
            let window = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.title = L10n.fmt("%@ 剪贴板", AppBrand.name)
            window.isFloatingPanel = true
            // Keep the shelf on screen while the original app accepts the
            // paste. AppKit must not hide it before our slide-out animation.
            window.hidesOnDeactivate = false
            window.level = ShelfLayout.windowLevel
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isReleasedWhenClosed = false
            let hosting = ShelfHostingView(rootView: ShelfView(controller: self))
            hosting.sizingOptions = []
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            shelfHosting = hosting
            let surface: NSView
            if #available(macOS 26.0, *) {
                // Liquid Glass changes its rendering in a key window. The
                // backdrop stays non-key when keyboard focus is transferred.
                let backdrop = ShelfBackdropPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                backdrop.title = L10n.fmt("%@ 面板背景", AppBrand.name)
                backdrop.isFloatingPanel = true
                backdrop.level = window.level
                backdrop.collectionBehavior = window.collectionBehavior
                backdrop.hidesOnDeactivate = false
                backdrop.isOpaque = false
                backdrop.backgroundColor = .clear
                backdrop.hasShadow = true
                backdrop.isReleasedWhenClosed = false
                backdrop.ignoresMouseEvents = true
                surface = ShelfMaterial.makeSurface(containing: NSView(), strength: shelfAppearance.glassStrength)
                backdrop.contentView = surface
                window.hasShadow = false
                window.contentView = hosting
                shelfBackdrop = backdrop
            } else {
                surface = ShelfMaterial.makeSurface(containing: hosting, strength: shelfAppearance.glassStrength)
                window.contentView = surface
            }
            window.initialFirstResponder = hosting
            diagnostic("shelf-material=\(type(of: surface)) reduce-transparency=\(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)")
            window.onResignKey = { [weak self] in
                Task { @MainActor in
                    self?.dismissAfterDeactivation()
                }
            }
            panel = window
        }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen, let panel else { return }
        let frame = ShelfLayout.frame(in: screen.frame, visibleFrame: screen.visibleFrame, appearance: shelfAppearance)
        let wasVisible = panel.isVisible
        let revision = shelfTransition.show()
        shelfRestingFrame = frame
        shelfScreenFrame = screen.frame
        diagnostic("shelf-frame=\(NSStringFromRect(frame)) usable-frame=\(NSStringFromRect(screen.visibleFrame))")
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Start fully below this display. Reversing a dismissal preserves its current position.
        if !wasVisible {
            let startFrame = animate ? ShelfLayout.offscreenFrame(for: frame, screen: screen.frame, position: shelfAppearance.position) : frame
            let startAlpha: CGFloat = animate && shelfAppearance.position == .center ? 0 : 1
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = startAlpha
            shelfBackdrop?.setFrame(startFrame, display: false)
            shelfBackdrop?.alphaValue = startAlpha
        }
        diagnostic("shelf-appearance=\(shelfAppearance.displayMode.rawValue)/\(shelfAppearance.position.rawValue)")
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        shelfBackdrop?.order(.below, relativeTo: panel.windowNumber)
        diagnostic("shelf-visible=\(panel.isVisible)")
        diagnostic("shelf-show-start=\(NSStringFromRect(panel.frame))")
        panel.makeFirstResponder(shelfHosting)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? ShelfLayout.showDuration : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
            shelfBackdrop?.animator().alphaValue = 1
            shelfBackdrop?.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.shelfTransition.finishShowing(revision) else { return }
                self.diagnostic("shelf-show-complete")
            }
        }
        scheduleRecognition()
    }

    func hideShelf(restoreFocus: Bool = true) {
        #if DIRECT_DIST && !APP_STORE
        cancelDirectPaste()
        #endif
        store.setSyncPanelVisible(false)
        diagnostic("shelf-hide")
        quickModifierHeld = false
        guard let panel, panel.isVisible else {
            shelfBackdrop?.orderOut(nil)
            if restoreFocus { previousApp?.activate(options: []) }
            flushPendingCopiedClips()
            return
        }
        guard let revision = shelfTransition.hide() else { return }
        let target = restoreFocus ? previousApp : nil
        let destination = ShelfLayout.offscreenFrame(for: shelfRestingFrame, screen: shelfScreenFrame, position: shelfAppearance.position)
        panel.ignoresMouseEvents = true
        diagnostic("shelf-hide-start=\(NSStringFromRect(panel.frame)) destination=\(NSStringFromRect(destination))")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : ShelfLayout.hideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let endAlpha: CGFloat = self.shelfAppearance.position == .center ? 0 : 1
            panel.animator().alphaValue = endAlpha
            panel.animator().setFrame(destination, display: true)
            shelfBackdrop?.animator().alphaValue = endAlpha
            shelfBackdrop?.animator().setFrame(destination, display: true)
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.shelfTransition.finishHiding(revision) else { return }
                self.shelfBackdrop?.orderOut(nil)
                panel.orderOut(nil)
                self.shelfBackdrop?.alphaValue = 1
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
                self.diagnostic("shelf-hide-complete")
                // Do not steal focus if the user switched apps during the animation.
                if NSApp.isActive { target?.activate(options: []) }
                self.flushPendingCopiedClips()
            }
        }
    }

    private func dismissAfterDeactivation() {
        if store.isDemo, ProcessInfo.processInfo.arguments.contains("--keep-demo-open") { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !NSApp.isActive, self.panel?.isVisible == true,
                  self.panel?.isKeyWindow == false, self.panel?.attachedSheet == nil else { return }
            #if DIRECT_DIST && !APP_STORE
            guard self.pendingDirectPaste == nil else { return }
            #endif
            self.hideShelf(restoreFocus: false)
        }
    }

    func choose(_ clip: Clip, modifiers: NSEvent.ModifierFlags = []) {
        focusSearch(false)
        selection.choose(clip.id, in: visibleClips.map(\.id), extending: modifiers.contains(.shift),
                         toggling: modifiers.contains(.command))
    }

    func resetSelection() { selection.reset(to: visibleClips.first?.id) }

    func focusSearch(_ focused: Bool, selectAll: Bool = false) {
        searchFocused = focused
        if focused, let field = searchField, let window = field.window {
            if field.stringValue != query { field.stringValue = query }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() as? NSTextView {
                editor.setSelectedRange(NSRange(location: selectAll ? 0 : (query as NSString).length,
                                                length: selectAll ? (query as NSString).length : 0))
            }
        } else if !focused { panel?.makeFirstResponder(shelfHosting) }
    }

    func switchTab(direction: Int) {
        let ordered = tabs
        let current = ordered.firstIndex(of: filter) ?? 0
        switchFilter(ordered[max(0, min(ordered.count - 1, current + direction))])
        diagnostic("tab-index=\(tabs.firstIndex(of: filter) ?? 0)")
    }

    func switchFilter(_ value: ClipFilter) {
        filter = value
        query = ""
        searchScope = SearchScope()
        showSearchFilters = false
        focusSearch(false)
        resetSelection()
    }

    func selectionForContext(_ clip: Clip) -> [Clip] {
        selection.ids.contains(clip.id) ? selectedClips : [clip]
    }

    func deleteSelection(_ clips: [Clip]? = nil) {
        let clips = clips ?? selectedClips
        let removedIDs = Set(clips.map(\.id))
        let focused = selectedID
        let index = visibleClips.firstIndex { removedIDs.contains($0.id) } ?? 0
        store.delete(clips)
        let remaining = visibleClips
        if let focused, !removedIDs.contains(focused), remaining.contains(where: { $0.id == focused }) {
            selection.reconcile(with: remaining.map(\.id))
        } else {
            selection.reset(to: remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id)
        }
    }

    func jumpToItem() {
        guard let clip = selectedClip, selectedClips.count == 1 else { return }
        let board = store.boards.first { clip.boardIDs.contains($0.id) }
        switchFilter(board.map { .board($0.id) } ?? .history)
        selection.reset(to: clip.id)
    }

    func openSelectedItem() {
        guard let clip = selectedClip, [.link, .file].contains(clip.kind) else { return }
        for line in clip.text.split(separator: "\n") {
            if let url = URL(string: String(line)), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @discardableResult func copy(_ clip: Clip, plainText: Bool = false, to pasteboard: NSPasteboard = .general) -> Bool {
        guard write(clip, plainText: plainText, to: pasteboard) else { return false }
        recordCopiedClips([clip])
        flash(L10n.tr("已复制到剪贴板"))
        return true
    }

    func acknowledgeOwnClipboardChange(on pasteboard: NSPasteboard = .general) {
        if pasteboard.name == NSPasteboard.general.name { lastChangeCount = pasteboard.changeCount }
    }

    func recordCopiedClips(_ clips: [Clip], at date: Date = .now) {
        guard store.markCopied(clips, at: date) else { return }
        lastCopiedClipID = clips.first?.id
        copyScrollRevision &+= 1
    }

    func flushPendingCopiedClips() {
        let pending = pendingCopiedClips
        pendingCopiedClips.removeAll()
        for copy in pending { recordCopiedClips(copy.clips, at: copy.copiedAt) }
    }

    @discardableResult func copyAndDismiss(_ clip: Clip, plainText: Bool = false, to pasteboard: NSPasteboard = .general,
                                          dismissShelf: (@MainActor () -> Void)? = nil) -> Bool {
        guard write(clip, plainText: plainText, to: pasteboard) else { return false }
        pendingCopiedClips.append(([clip], .now))
        #if !APP_STORE
        if ProcessInfo.processInfo.arguments.contains("--diagnostics"), !plainText {
            let restored = ClipboardCapture.read(pasteboard, source: nil)?.payload.fingerprint
            diagnostic("copy-roundtrip=\(restored == clip.fingerprint)")
        }
        #endif
        if let dismissShelf { dismissShelf() } else { hideShelf() }
        return true
    }

    @discardableResult func copySelection(_ clips: [Clip]? = nil, plainText: Bool = false, dismiss: Bool = false,
                                         to pasteboard: NSPasteboard = .general, dismissShelf: (@MainActor () -> Void)? = nil) -> Bool {
        let clips = clips ?? selectedClips
        guard !clips.isEmpty else { return false }
        let plainText = plainText || (UserDefaults.standard.bool(forKey: "alwaysPlainText") && clips.allSatisfy { [.text, .link, .color].contains($0.kind) })
        if clips.count == 1 {
            return dismiss ? copyAndDismiss(clips[0], plainText: plainText, to: pasteboard, dismissShelf: dismissShelf) : copy(clips[0], plainText: plainText, to: pasteboard)
        }
        let payloads = clips.compactMap { store.payload(for: $0) }
        guard payloads.count == clips.count,
              let payload = ClipboardCapture.selectionPayload(clips: clips, payloads: payloads, plainText: plainText) else {
            flash(L10n.tr("所选内容无法作为纯文本复制"))
            return false
        }
        guard ClipboardCapture.write(payload, to: pasteboard) else { flash(L10n.tr("无法写入剪贴板")); return false }
        acknowledgeOwnClipboardChange(on: pasteboard)
        if dismiss {
            pendingCopiedClips.append((clips, .now))
            if let dismissShelf { dismissShelf() } else { hideShelf() }
        } else {
            recordCopiedClips(clips)
            flash(L10n.fmt("已复制 %lld 项", clips.count))
        }
        return true
    }

    func dragProvider(for clip: Clip) -> NSItemProvider {
        let provider = NSItemProvider()
        let dragged = selectionForContext(clip)
        if let data = try? JSONEncoder().encode(dragged.map(\.id)) {
            provider.registerDataRepresentation(forTypeIdentifier: ClipboardCapture.clipDragType, visibility: .ownProcess) { completion in
                completion(data, nil)
                return nil
            }
        }
        if let representations = store.payload(for: clip)?.items.first {
            for representation in representations {
                provider.registerDataRepresentation(forTypeIdentifier: representation.type, visibility: .all) { completion in
                    completion(representation.data, nil)
                    return nil
                }
            }
        }
        return provider
    }

    func boardDragProvider(_ board: Pinboard) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: ClipboardCapture.boardDragType, visibility: .ownProcess) { completion in
            completion(Data(board.id.utf8), nil)
            return nil
        }
        return provider
    }

    func acceptDrop(_ providers: [NSItemProvider], on board: Pinboard) -> Bool {
        guard requirePaidFeature() else { return false }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(ClipboardCapture.clipDragType) }) {
            provider.loadDataRepresentation(forTypeIdentifier: ClipboardCapture.clipDragType) { [weak self] data, _ in
                guard let data, let ids = try? JSONDecoder().decode([String].self, from: data) else { return }
                Task { @MainActor in
                    guard let self else { return }
                    self.store.setBoard(self.store.clips.filter { ids.contains($0.id) }, boardID: board.id, included: true)
                    self.flash(L10n.fmt("已加入「%@」", board.name))
                }
            }
            return true
        }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(ClipboardCapture.boardDragType) }) {
            provider.loadDataRepresentation(forTypeIdentifier: ClipboardCapture.boardDragType) { [weak self] data, _ in
                guard let data, let id = String(data: data, encoding: .utf8) else { return }
                Task { @MainActor in self?.store.moveBoard(id, before: board.id) }
            }
            return true
        }
        return false
    }

    private func write(_ clip: Clip, plainText: Bool = false, to pasteboard: NSPasteboard = .general) -> Bool {
        let result: Bool
        let plainText = plainText || (UserDefaults.standard.bool(forKey: "alwaysPlainText") && [.text, .link, .color].contains(clip.kind))
        if plainText {
            guard let payload = store.payload(for: clip) else { return false }
            let text = ClipboardCapture.plainText(in: payload, fallback: clip.text)
            guard !text.isEmpty else { flash(L10n.tr("这条内容没有文本")); return false }
            pasteboard.clearContents()
            result = pasteboard.setString(text, forType: .string)
        } else {
            guard let payload = store.payload(for: clip) else { return false }
            result = ClipboardCapture.write(payload, to: pasteboard)
        }
        acknowledgeOwnClipboardChange(on: pasteboard)
        if !result { flash(L10n.tr("无法写入剪贴板")) }
        return result
    }

    func copySelectionAndDismiss(_ clips: [Clip]? = nil, plainText: Bool = false, requestPaste: Bool = false) {
        let clips = clips ?? selectedClips
        // File URLs are references. The original file may live on another Mac.
        for clip in clips where clip.kind == .file {
            if let payload = store.payload(for: clip) {
                let urls = payload.items.flatMap { $0 }.filter { $0.type == NSPasteboard.PasteboardType.fileURL.rawValue }
                    .compactMap { String(data: $0.data, encoding: .utf8) }.compactMap(URL.init(string:))
                if urls.contains(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
                    flash(L10n.tr("原文件在这台 Mac 上不存在；当前同步的是文件引用"))
                    return
                }
            }
        }
        #if DIRECT_DIST && !APP_STORE
        if requestPaste, !store.isDemo, commerce.allowsPaidFeatures {
            if let target = previousApp, !target.isTerminated {
                if DirectPasteService.isAuthorized {
                    let copied = copySelection(clips, plainText: plainText, dismiss: true, dismissShelf: {
                        self.pasteBeforeHidingShelf(to: target)
                    })
                    if !copied { Self.directPasteLog.info("Unable to copy the selection before direct paste") }
                    return
                } else {
                    _ = copySelection(clips, plainText: plainText, dismiss: true)
                    promptDirectPastePermissionIfNeeded()
                    return
                }
            }
            Self.directPasteLog.info("No target application for direct paste")
        }
        #endif
        _ = copySelection(clips, plainText: plainText, dismiss: true)
    }

    #if DIRECT_DIST && !APP_STORE
    @ObservationIgnored private var promptedDirectPasteThisSession = false

    private func promptDirectPastePermissionIfNeeded() {
        guard !promptedDirectPasteThisSession else { return }
        promptedDirectPasteThisSession = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !DirectPasteService.isAuthorized else { return }
            let alert = NSAlert()
            alert.messageText = L10n.tr("开启回车直接粘贴")
            alert.informativeText = L10n.tr("当前内容已复制到剪贴板（可先按 ⌘V 粘贴）。\n\n授予「小贴官网版」辅助功能权限后，按回车即可直接粘贴到原输入框。如果升级后列表里已有勾选但仍不生效，请先选中旧条目点「-」移除再重新开启。")
            alert.addButton(withTitle: L10n.tr("前往授权…"))
            alert.addButton(withTitle: L10n.tr("暂不开启"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                _ = DirectPasteService.requestAccess(prompt: true)
                DirectPasteService.openAccessibilitySettings()
            }
        }
    }

    private func cancelDirectPaste() {
        pendingDirectPaste?.cancel()
        pendingDirectPaste = nil
    }

    private func pasteBeforeHidingShelf(to target: NSRunningApplication) {
        let targetPID = target.processIdentifier
        let sourcePID = ProcessInfo.processInfo.processIdentifier
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let panel, panel.isVisible, !target.isTerminated,
              frontmostPID == targetPID || frontmostPID == sourcePID else {
            Self.directPasteLog.info("Direct paste cancelled before transferring focus")
            hideShelf(restoreFocus: false)
            return
        }

        let changeCount = lastChangeCount
        panel.ignoresMouseEvents = true
        if frontmostPID == sourcePID { NSApp.yieldActivation(to: target) }
        panel.resignKey()
        if frontmostPID == sourcePID { _ = target.activate(options: []) }

        pendingDirectPaste = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled, let self {
                    self.pendingDirectPaste = nil
                    self.hideShelf(restoreFocus: false)
                }
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.6
            var focusedSince: TimeInterval?
            while !Task.isCancelled {
                let now = ProcessInfo.processInfo.systemUptime
                let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard now < deadline, !target.isTerminated, NSPasteboard.general.changeCount == changeCount,
                      frontmost == nil || frontmost == targetPID || frontmost == sourcePID else {
                    Self.directPasteLog.info("Direct paste cancelled because focus or clipboard changed, or activation timed out")
                    return
                }
                if frontmost == targetPID && target.isActive && panel.isKeyWindow == false {
                    if let focusedSince, now - focusedSince >= 0.02 { break }
                    if focusedSince == nil { focusedSince = now }
                } else { focusedSince = nil }
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let posted = DirectPasteService.postPaste(to: targetPID)
            Self.directPasteLog.info("Direct paste posted: \(posted)")
            if posted { try? await Task.sleep(for: .milliseconds(32)) }
        }
    }
    #endif

    func preview(_ clip: Clip) {
        hideShelf(restoreFocus: false)
        previewWindow?.orderOut(nil)
        let items = selectionForContext(clip)
        let session = PreviewSession(items: items, selected: clip.id, controller: self)
        let window = PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = L10n.tr("内容预览")
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PreviewGallery(session: session))
        window.onMove = { session.move($0) }
        window.onClose = { [weak self] in self?.showShelf(resetSelection: false) }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        diagnostic("preview-visible=\(window.isVisible)")
        previewWindow = window
    }

    func hidePreview() { previewWindow?.orderOut(nil) }

    func openSettings() {
        store.requestSync()
        hideShelf(restoreFocus: false)
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 510),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = L10n.fmt("%@ 设置", AppBrand.name)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PreferencesView(controller: self))
            settingsWindow = window
        }
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openPrivacyPolicy() {
        if privacyWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 650),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = L10n.tr("小贴隐私政策")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PrivacyPolicyView())
            privacyWindow = window
        }
        privacyWindow?.center(); privacyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openRecordingNotice() {
        hideShelf(restoreFocus: false)
        if recordingNoticeWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 420),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = L10n.tr("启用小贴记录")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: RecordingNoticeView(controller: self))
            recordingNoticeWindow = window
        }
        recordingNoticeWindow?.center(); recordingNoticeWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeRecordingNotice() { recordingNoticeWindow?.orderOut(nil) }

    func acceptRecording() {
        // Do not capture the item that was on the clipboard before consent.
        lastChangeCount = NSPasteboard.general.changeCount
        privacy.accept(); paused = false
        closeRecordingNotice()
        if !commerce.allowsPaidFeatures { openPurchase() }
    }

    func withdrawRecording() {
        privacy.withdraw(); paused = true
        lastChangeCount = NSPasteboard.general.changeCount
        stopStack()
    }

    func toggleRecordingPause() {
        if !privacy.allowsRecording { openRecordingNotice() }
        else { setPaused(!paused) }
    }

    func setPaused(_ value: Bool) {
        if !value && !requirePaidFeature() { return }
        if !value && !privacy.allowsRecording { openRecordingNotice(); return }
        lastChangeCount = NSPasteboard.general.changeCount
        paused = value
    }

    @discardableResult func eraseLibrary(clearClipboard: Bool = false) -> Bool {
        guard editorWindow?.session?.changed != true else {
            store.errorMessage = L10n.tr("请先保存或关闭正在编辑的内容，再全部删除。")
            return false
        }
        withdrawRecording()
        recognitionTask?.cancel(); recognitionTask = nil
        stopStack(); pasteStack.clear()
        guard store.eraseLibrary() else { return false }
        previewWindow?.onClose = nil; previewWindow?.close(); previewWindow = nil
        editorWindow?.onClose = nil; editorWindow?.orderOut(nil); editorWindow = nil
        query = ""; searchScope = SearchScope(); filter = .history; selection.reset(to: nil)
        hideShelf(restoreFocus: false)
        if clearClipboard { NSPasteboard.general.clearContents() }
        lastChangeCount = NSPasteboard.general.changeCount
        flash(L10n.tr("已全部删除并停止记录"))
        return true
    }

    func flash(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    @discardableResult func handleKey(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let character = event.charactersIgnoringModifiers?.lowercased()
        let plainText = event.modifierFlags.contains(bindings.plainModifier.flag)
        let editing = searchFocused || panel?.firstResponder is NSTextView
        if editing, (searchField?.currentEditor() as? NSTextView)?.hasMarkedText() == true,
           [36, 76, 53, 48].contains(event.keyCode) { return false }
        if event.keyCode == 53 {
            if showSearchFilters { showSearchFilters = false; diagnostic("filters-dismiss") }
            else if isSearching || searchFocused { query = ""; searchScope = SearchScope(); focusSearch(false); resetSelection(); diagnostic("search-reset") }
            else { diagnostic("shelf-escape"); hideShelf() }
            return true
        }
        // Route modified arrows before the search editor and card arrow navigation.
        if bindings.previousBoard.matches(event) || bindings.nextBoard.matches(event) {
            switchTab(direction: bindings.nextBoard.matches(event) ? 1 : -1)
            return true
        }
        if command, [125, 126].contains(event.keyCode) {
            focusSearch(false)
            selection.reset(to: event.keyCode == 125 ? visibleClips.last?.id : visibleClips.first?.id)
            return true
        }
        if command, character == "," { openSettings(); return true }
        if command, character == "f" {
            if searchFocused { showSearchFilters.toggle() }
            else { focusSearch(true, selectAll: true) }
            return true
        }
        if command, shift, character == "n" {
            focusSearch(false)
            NotificationCenter.default.post(name: .createShelfBoard, object: nil)
            return true
        }
        if bindings.stack.matches(event) { toggleStack(); return true }
        if command, !editing, character == "n" { openEditor(); return true }
        if command, !editing, character == "r" { if let clip = selectedClip { renameClip(clip) }; return true }
        if command, !editing, character == "e" { if let clip = selectedClip { openEditor(clip) }; return true }
        if command, !editing, character == "z" { performHistory(redoing: shift); return true }
        if command, character == "t" { toggleRecordingPause(); return true }
        if event.keyCode == 48 { focusSearch(!editing); return true }
        if command, !editing, character == "a" {
            selection.selectAll(in: visibleClips.map(\.id)); return true
        }
        if command, character == "c", !editing {
            copySelection(); return true
        }
        if command, !editing, character == "g" { jumpToItem(); return true }
        if command, !editing, character == "o" { openSelectedItem(); return true }
        let quickIndex = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8][Int(event.keyCode)]
        let quickFlags = event.modifierFlags.intersection(ShortcutBinding.relevant)
        let allowedQuickFlags = bindings.quickModifier.flag.union(bindings.plainModifier.flag)
        if quickFlags.contains(bindings.quickModifier.flag), quickFlags.subtracting(allowedQuickFlags).isEmpty,
           let quickIndex, visibleClips.indices.contains(quickIndex) {
            copySelectionAndDismiss([visibleClips[quickIndex]], plainText: plainText); return true
        }
        if [36, 76].contains(event.keyCode) {
            if editing { focusSearch(false) }
            else { copySelectionAndDismiss(plainText: plainText, requestPaste: true) }
            return true
        }
        if !editing, let direction = shelfAppearance.navigationDirection(for: event.keyCode), !visibleClips.isEmpty {
            selection.move(in: visibleClips.map(\.id), direction: direction, extending: shift)
            return true
        }
        if !editing, event.keyCode == 49, let clip = selectedClip { preview(clip); return true }
        if !editing, [51, 117].contains(event.keyCode) { deleteSelection(); return true }
        if !editing, [125, 126, 115, 119, 116, 121].contains(event.keyCode) { return false }
        if !editing, !command, let text = event.characters, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            focusSearch(true)
            if let editor = searchField?.currentEditor() as? NSTextView {
                editor.keyDown(with: event)
            } else { query += text }
            return true
        }
        return false
    }
}

/// Stale animation completions must never hide a shelf that was reopened in the meantime.
struct ShelfTransition {
    enum Phase { case hidden, showing, visible, hiding }
    private(set) var phase: Phase = .hidden
    private(set) var revision: UInt64 = 0

    mutating func show() -> UInt64 {
        revision &+= 1
        phase = .showing
        return revision
    }

    mutating func hide() -> UInt64? {
        guard phase != .hidden, phase != .hiding else { return nil }
        revision &+= 1
        phase = .hiding
        return revision
    }

    mutating func finishShowing(_ value: UInt64) -> Bool {
        guard revision == value, phase == .showing else { return false }
        phase = .visible
        return true
    }

    mutating func finishHiding(_ value: UInt64) -> Bool {
        guard revision == value, phase == .hiding else { return false }
        phase = .hidden
        return true
    }
}

final class ShelfPanel: NSPanel {
    var onResignKey: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

final class ShelfBackdropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class ShelfHostingView: NSHostingView<ShelfView> {
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }
}

final class PreviewWindow: NSWindow {
    var onClose: (() -> Void)?
    var onMove: ((Int) -> Void)?
    override func close() {
        super.close()
        onClose?()
    }
    override func keyDown(with event: NSEvent) {
        if [49, 53].contains(event.keyCode) { close() }
        else if [123, 124].contains(event.keyCode) { onMove?(event.keyCode == 123 ? -1 : 1) }
        else { super.keyDown(with: event) }
    }
}

extension Notification.Name {
    static let createShelfBoard = Notification.Name("ClipDeck.createBoard")
}
