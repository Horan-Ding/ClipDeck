import AppKit
import SwiftUI
import QuartzCore
import XCTest
@testable import ClipDeck

@MainActor final class RemotePreviewTests: XCTestCase {
    func testRenderNativeWindowLayoutsWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CLIPDECK_RENDER_PREVIEWS"] == "1" else {
            throw XCTSkip("Native previews run only on the explicitly selected remote test host")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        guard let screen = NSScreen.main else { throw XCTSkip("Remote host has no graphical session") }
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/remote-previews")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cases: [(String, ShelfAppearance)] = [
            ("cards-bottom", ShelfAppearance()),
            ("cards-right", ShelfAppearance(position: .right)),
            ("list-center", ShelfAppearance(displayMode: .list, position: .center))
        ]
        for (name, appearance) in cases {
            let controller = AppController(demo: true)
            for _ in 0..<150 where !controller.store.ready { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(controller.store.ready)
            controller.setShelfDisplayMode(appearance.displayMode)
            controller.setShelfPosition(appearance.position)
            controller.resetSelection()
            let hosting = NSHostingView(rootView: ShelfView(controller: controller))
            hosting.sizingOptions = []
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            let frame = ShelfLayout.frame(in: screen.frame, visibleFrame: screen.visibleFrame, appearance: appearance)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            let surface = ShelfMaterial.makeSurface(containing: hosting, strength: appearance.glassStrength)
            window.contentView = surface
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(500))
            surface.layoutSubtreeIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            hosting.needsDisplay = true
            hosting.display()
            surface.display()
            CATransaction.flush()
            func descendants(of view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants(of: $0) } }
            let scrollViews = descendants(of: surface).compactMap { $0 as? NSScrollView }
            XCTAssertFalse(scrollViews.isEmpty)
            XCTAssertTrue(scrollViews.allSatisfy { !$0.hasVerticalScroller && !$0.hasHorizontalScroller }, "Hide both legacy and overlay scrollbars")
            XCTAssertGreaterThan(hosting.bounds.width, 100)
            XCTAssertGreaterThan(hosting.bounds.height, 100)
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            var colors = Set<String>()
            for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 24)) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 20)) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.1 else { continue }
                    colors.insert("\(Int(color.redComponent * 10)),\(Int(color.greenComponent * 10)),\(Int(color.blueComponent * 10))")
                }
            }
            XCTAssertGreaterThan(colors.count, 4, "Reject blank captures instead of reporting a visual pass")
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 1000)
            try png.write(to: folder.appendingPathComponent(name + ".png"))
            let metadata: [String: Any] = ["frame": NSStringFromRect(frame), "material": String(describing: type(of: surface)),
                                           "effectAlpha": surface.alphaValue, "foregroundAlpha": hosting.alphaValue,
                                           "scrollViewCount": scrollViews.count, "capture": "foreground-layout"]
            try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys, .prettyPrinted])
                .write(to: folder.appendingPathComponent(name + ".json"))
            window.orderOut(nil)
            window.close()
        }
    }

    func testPrivacyNoticePolicyAndSettingsRenderWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CLIPDECK_RENDER_PREVIEWS"] == "1" else { throw XCTSkip("Remote UI validation only") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory); NSApp.finishLaunching()
        let suite = "PrivacyPreview.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipStore(inMemory: true)
        for _ in 0..<150 where !store.ready { try await Task.sleep(for: .milliseconds(20)) }
        let controller = AppController(demo: false, store: store, privacyDefaults: defaults)
        let cases: [(String, AnyView, NSSize)] = [
            ("cloud-settings", AnyView(CloudSyncSettingsView(controller: controller)), NSSize(width: 520, height: 430)),
            ("privacy-notice", AnyView(RecordingNoticeView(controller: controller)), NSSize(width: 500, height: 420)),
            ("privacy-policy", AnyView(PrivacyPolicyView()), NSSize(width: 600, height: 650)),
            ("privacy-settings", AnyView(PrivacySettingsView(controller: controller, excludedBundleIDs: .constant("com.apple.keychainaccess"))), NSSize(width: 520, height: 510))
        ]
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/remote-previews")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, root, size) in cases {
            let hosting = NSHostingView(rootView: root)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = hosting
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(400))
            hosting.layoutSubtreeIfNeeded(); hosting.display(); window.displayIfNeeded()
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5000, "Reject blank privacy previews")
            var visibleSamples = 0
            var colors = Set<String>()
            for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 40)) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 40)) {
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
                    visibleSamples += 1
                    colors.insert("\(Int(c.redComponent * 20)),\(Int(c.greenComponent * 20)),\(Int(c.blueComponent * 20))")
                }
            }
            XCTAssertGreaterThan(visibleSamples, 500, "Privacy preview must include its native window background")
            XCTAssertGreaterThan(colors.count, 3, "Reject solid or empty captures")
            try png.write(to: folder.appendingPathComponent(name + ".png"))
            window.orderOut(nil); window.close()
        }
        XCTAssertFalse(controller.privacy.allowsRecording, "Rendering the notice must never grant consent")
    }

    func testNativeGlassContainerPreservesSearchAndCardKeyboardFocusWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["CLIPDECK_RENDER_PREVIEWS"] == "1" else { throw XCTSkip("Remote UI validation only") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let controller = AppController(demo: true)
        for _ in 0..<150 where !controller.store.ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(controller.store.ready)
        controller.showShelf()
        try await Task.sleep(for: .milliseconds(400))
        // XCTest's command-line host doesn't receive AppKit key-window activation.
        // Inspect the controller's real panel and its responder chain directly.
        let window = try XCTUnwrap(controller.presentationWindow)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.firstResponder is ShelfHostingView)
        controller.focusSearch(true)
        XCTAssertNotNil(controller.searchField?.currentEditor())
        controller.focusSearch(false)
        XCTAssertTrue(window.firstResponder is ShelfHostingView)
        controller.hideShelf(restoreFocus: false)
        // This command-line test covers the responder chain only. Native window
        // animations are checked in a separately launched .app with an AppKit loop.
        window.orderOut(nil)
    }
}
