// Isolated source-view exports. This file is never included in the shipping target.
import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import QuartzCore
import ScreenCaptureKit

private let paper = Color(red: 0.953, green: 0.963, blue: 0.933)
private let forest = Color(red: 0.12, green: 0.28, blue: 0.23)

@MainActor private final class MarketingCommerceFixture: CommerceClient {
    func offers() async throws -> [CommerceOffer] {
        [CommerceOffer(product: .trial, displayPrice: "免费", price: 0),
         CommerceOffer(product: .lifetime, displayPrice: "¥68.00", price: 68)]
    }
    func snapshot() async throws -> CommerceSnapshot {
        let value = CommerceTransaction(id: 1, product: .lifetime, originalPurchaseDate: .now, signedDate: .now, revoked: false)
        return CommerceSnapshot(current: [value], history: [value])
    }
    func purchase(_ product: CommerceProduct) async throws -> CommercePurchaseResult { throw CommerceError.unavailable }
    func restore() async throws { throw CommerceError.unavailable }
    func updates() -> AsyncStream<CommerceEvent> { AsyncStream { $0.finish() } }
    func finish(_ transaction: UInt64) async {}
}

private struct MarketingCanvas<Content: View>: View {
    let number: String
    let title: String
    let subtitle: String
    let content: Content
    init(number: String, title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.number = number; self.title = title; self.subtitle = subtitle; self.content = content()
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [paper, Color(red: 0.86, green: 0.92, blue: 0.86)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.white.opacity(0.2)).frame(width: 750, height: 750).offset(x: 780, y: -330)
            VStack(alignment: .leading, spacing: 18) {
                Text("小贴 / macOS").font(.system(size: 15, weight: .medium)).tracking(2).foregroundStyle(forest.opacity(0.65))
                Text(title).font(.system(size: 44, weight: .semibold, design: .rounded)).lineSpacing(5).foregroundStyle(forest)
                Text(subtitle).font(.system(size: 17)).foregroundStyle(forest.opacity(0.72)).lineSpacing(6)
            }.padding(.leading, 62).padding(.top, 47)
            Text(number).font(.system(size: 12, weight: .medium, design: .monospaced)).tracking(2)
                .foregroundStyle(forest.opacity(0.5)).position(x: 1160, y: 66)
            content
        }.frame(width: 1280, height: 800).environment(\.colorScheme, .light)
    }
}

private struct SourceShelf: NSViewRepresentable {
    let controller: AppController
    let size: NSSize
    func makeNSView(context: Context) -> NSView {
        let hosting = NSHostingView(rootView: ShelfView(controller: controller))
        let material = ShelfMaterial.makeSurface(containing: hosting, strength: 1)
        material.frame = NSRect(origin: .zero, size: size)
        return material
    }
    func updateNSView(_ view: NSView, context: Context) {
        view.frame.size = size
        ShelfMaterial.update(view, strength: 1)
    }
}

@main private struct StoreCaptureRunner {
    @MainActor static func main() {
        let delegate = CaptureAppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor private final class CaptureAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await StoreMarketingCapture.capture(); NSApp.terminate(nil) }
            catch { FileHandle.standardError.write(Data("Capture failed: \(error)\n".utf8)); exit(1) }
        }
    }
}

private enum StoreMarketingCapture {
    @MainActor static func capture() async throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Output directory required") }
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .aqua)
        let commerce = CommerceController(enabled: true, client: MarketingCommerceFixture(), clock: CommerceClock(defaults: nil))
        await commerce.refresh(); await commerce.loadProducts()
        let controller = AppController(demo: true, commerce: commerce)
        for _ in 0..<100 where !controller.store.ready { try await Task.sleep(for: .milliseconds(50)) }
        guard controller.store.ready, controller.store.clips.count >= 6, controller.store.isDemo,
              !controller.store.cloudEnabled else { fatalError("Isolated demo store unavailable") }
        // Do not call controller.start(): no capture, global shortcuts, or cloud traffic.
        controller.resetSelection()
        try await export(MarketingCanvas(number: "01 / 图文历史", title: "复制过的文字和图片，\n随时找回来。", subtitle: "把文字、图片、链接和灵感，收在随手可及的面板里。") {
            SourceShelf(controller: controller, size: NSSize(width: 1264, height: 372))
                .frame(width: 1264, height: 372).position(x: 640, y: 602)
        }, to: out.appendingPathComponent("01-history.png"))

        for (index, text) in ["灵感清单\n\n给想法留一个位置。\n把下一步写下来，\n让灵感慢慢成为作品。", "写给今天的灵感\n\n少一点来回查找，\n多一点专心创作。"].enumerated() {
            let payload = PastePayload(items: [[PasteRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]])
            _ = controller.store.insert(CapturedClip(payload: payload, kind: .text, text: text, sourceName: "备忘录", sourceBundleID: "com.apple.Notes"),
                                        at: .now.addingTimeInterval(-Double(index+1)*600))
        }
        controller.query = "灵感"; controller.resetSelection()
        try await export(MarketingCanvas(number: "02 / 快捷取用", title: "键盘一按，\n内容就在手边。", subtitle: "⌘⇧V 呼出 · 方向键选择 · 回车复制\n回到原 App 后按 ⌘V 粘贴。") {
            SourceShelf(controller: controller, size: NSSize(width: 1264, height: 372))
                .frame(width: 1264, height: 372).position(x: 640, y: 602)
        }, to: out.appendingPathComponent("02-search.png"))

        controller.query = ""; controller.setShelfDisplayMode(.list); controller.setShelfPosition(.center); controller.resetSelection()
        try await export(MarketingCanvas(number: "03 / 自由布局", title: "卡片或列表，按习惯摆放。", subtitle: "上下左右贴边，列表还可以居中显示。") {
            SourceShelf(controller: controller, size: NSSize(width: 760, height: 560))
                .frame(width: 760, height: 560).position(x: 640, y: 501)
        }, to: out.appendingPathComponent("03-layout.png"))

        try await export(MarketingCanvas(number: "04 / 隐私设置", title: "留什么、怎么留，\n都由你决定。", subtitle: "记录前征求同意，随时暂停与撤回。\n忽略敏感应用，导出或删除自己的资料。\n\niCloud 同步由你单独选择启用。") {
            VStack(spacing: 0) {
                HStack { Text("小贴 · 隐私").font(.system(size: 13, weight: .medium)); Spacer(); Image(systemName: "hand.raised") }
                    .foregroundStyle(.secondary).padding(16).background(Color(nsColor: .windowBackgroundColor))
                Divider()
                PrivacySettingsView(controller: controller, excludedBundleIDs: .constant("com.1password.1password\ncom.apple.keychainaccess"))
            }.frame(width: 550, height: 640).background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(.black.opacity(0.08)))
                .shadow(color: .black.opacity(0.08), radius: 24, y: 12).position(x: 945, y: 430)
        }, to: out.appendingPathComponent("04-privacy.png"))
        try? controller.store.close()
        let report: [String: Any] = ["sourceViews": ["ShelfView", "PrivacySettingsView", "ShelfMaterial"],
            "syntheticDemoDataOnly": true, "syntheticEntitlementState": "purchased", "realPurchaseOccurred": false,
            "clipboardCaptureStarted": false, "cloudEnabled": false,
            "pixels": [2560, 1600], "alpha": false, "files": ["01-history.png", "02-search.png", "03-layout.png", "04-privacy.png"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: out.appendingPathComponent("capture-report.json"))
        print("Exported four source-view marketing images to \(out.path)")
    }

    @MainActor private static func export<V: View>(_ view: V, to file: URL) async throws {
        let size = NSSize(width: 1280, height: 800)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .white
        window.appearance = NSAppearance(named: .aqua)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.white.cgColor
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(700))
        hosting.layoutSubtreeIfNeeded()
        hosting.needsDisplay = true
        hosting.display()
        window.displayIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(150))
        let source: NSBitmapImageRep
        if #available(macOS 14.4, *) {
            // The SDK explicitly limits currentProcess to content capturable without
            // TCC consent. Never enumerate or capture the desktop or another app.
            let ownContent = try await SCShareableContent.currentProcess
            guard window.windowNumber > 0,
                  let ownWindow = ownContent.windows.first(where: {
                      $0.windowID == CGWindowID(window.windowNumber)
                      && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
                  }) else { fatalError("Own marketing window unavailable") }
            let configuration = SCStreamConfiguration()
            configuration.width = 2560; configuration.height = 1600
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.ignoreShadowsSingleWindow = true
            configuration.ignoreGlobalClipSingleWindow = true
            configuration.shouldBeOpaque = true
            configuration.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: ownWindow), configuration: configuration)
            source = NSBitmapImageRep(cgImage: image)
        } else {
            guard let legacy = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fatalError("View capture allocation failed") }
            hosting.cacheDisplay(in: hosting.bounds, to: legacy)
            source = legacy
        }
        if let png = source.representation(using: .png, properties: [:]) {
            let folder = file.deletingLastPathComponent()
            let diagnostics = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-diagnostics", isDirectory: true)
            try FileManager.default.createDirectory(at: diagnostics, withIntermediateDirectories: true)
            try png.write(to: diagnostics.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".source.png"))
        }
        if let data = source.bitmapData {
            let bytes = UnsafeBufferPointer(start: data, count: source.bytesPerRow * source.pixelsHigh)
            let samples = stride(from: 0, to: bytes.count, by: 101).map { bytes[$0] }
            FileHandle.standardError.write(Data("Source bitmap: \(source.pixelsWide)x\(source.pixelsHigh), alpha=\(source.hasAlpha), channels=\(source.samplesPerPixel), min=\(samples.min() ?? 0), max=\(samples.max() ?? 0)\n".utf8))
        }
        guard let image = source.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let graphics = CGContext(data: nil, width: 2560, height: 1600, bitsPerComponent: 8,
                                       bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { fatalError("Opaque bitmap allocation failed") }
        graphics.setFillColor(NSColor.white.cgColor)
        graphics.fill(CGRect(x: 0, y: 0, width: 2560, height: 1600))
        graphics.draw(image, in: CGRect(x: 0, y: 0, width: 2560, height: 1600))
        if let data = graphics.data {
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            let samples = stride(from: 0, to: graphics.bytesPerRow * graphics.height, by: 388).map { bytes[$0] }
            guard let low = samples.min(), let high = samples.max(), high-low > 30 else { fatalError("Blank capture rejected") }
        }
        guard let opaque = graphics.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { fatalError("PNG encoding failed") }
        CGImageDestinationAddImage(destination, opaque, nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("PNG write failed") }
    }
}
