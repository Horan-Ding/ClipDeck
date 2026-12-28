import AppKit

enum ShelfDisplayMode: String, Codable, CaseIterable, Identifiable {
    case cards, list
    var id: Self { self }
    var title: String { L10n.tr(self == .cards ? "卡片" : "列表") }
    var symbol: String { self == .cards ? "rectangle.grid.1x2" : "list.bullet" }
}

enum ShelfPosition: String, Codable, CaseIterable, Identifiable {
    case bottom, top, left, right, center
    var id: Self { self }
    var isSide: Bool { self == .left || self == .right }
    var title: String {
        switch self { case .bottom: L10n.tr("底部"); case .top: L10n.tr("顶部"); case .left: L10n.tr("左侧"); case .right: L10n.tr("右侧"); case .center: L10n.tr("居中") }
    }
    var symbol: String {
        switch self {
        case .bottom: "arrow.down.to.line"
        case .top: "arrow.up.to.line"
        case .left: "arrow.left.to.line"
        case .right: "arrow.right.to.line"
        case .center: "rectangle.center.inset.filled"
        }
    }
}

struct ShelfAppearance: Codable, Equatable {
    var displayMode: ShelfDisplayMode = .cards
    var position: ShelfPosition = .bottom
    var glassStrength: Double = 1
    static let `default` = ShelfAppearance()
    static let storageKey = "shelfAppearance.v1"
    var usesVerticalNavigation: Bool { displayMode == .list || position.isSide }
    var availablePositions: [ShelfPosition] { ShelfPosition.allCases.filter { displayMode == .list || $0 != .center } }
    var layoutKey: String { "\(displayMode.rawValue)/\(position.rawValue)" }
    var normalized: Self { Self(displayMode: displayMode, position: position, glassStrength: glassStrength) }

    init(displayMode: ShelfDisplayMode = .cards, position: ShelfPosition = .bottom, glassStrength: Double = 1) {
        self.displayMode = displayMode
        self.position = displayMode == .cards && position == .center ? .bottom : position
        self.glassStrength = glassStrength.isFinite ? min(1, max(0, glassStrength)) : 1
    }

    private enum CodingKeys: String, CodingKey { case displayMode, position, glassStrength, backgroundTransparency }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let legacyTransparency = try values.decodeIfPresent(Double.self, forKey: .backgroundTransparency)
        self.init(displayMode: try values.decodeIfPresent(ShelfDisplayMode.self, forKey: .displayMode) ?? .cards,
                  position: try values.decodeIfPresent(ShelfPosition.self, forKey: .position) ?? .bottom,
                  glassStrength: try values.decodeIfPresent(Double.self, forKey: .glassStrength) ?? legacyTransparency.map { 1 - $0 } ?? 1)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(displayMode, forKey: .displayMode)
        try values.encode(position, forKey: .position)
        try values.encode(glassStrength, forKey: .glassStrength)
    }

    func navigationDirection(for keyCode: UInt16) -> Int? {
        switch keyCode {
        case 123: -1
        case 124: 1
        case 126 where usesVerticalNavigation: -1
        case 125 where usesVerticalNavigation: 1
        default: nil
        }
    }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey), let value = try? JSONDecoder().decode(Self.self, from: data) else { return .default }
        return value
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

enum ShelfLayout {
    static let cardWidth: CGFloat = 248
    static let cardSize: CGFloat = 216
    static let headerHeight: CGFloat = 36
    static let cornerRadius: CGFloat = 22
    static let edgeInset: CGFloat = 8
    static let showDuration: TimeInterval = 0.28
    static let hideDuration: TimeInterval = 0.22
    static let windowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)

    static func frame(in screen: NSRect, visibleFrame: NSRect? = nil, appearance: ShelfAppearance = .default) -> NSRect {
        let top = min(screen.maxY, visibleFrame?.maxY ?? screen.maxY) - edgeInset
        let bottom = screen.minY + edgeInset
        let availableHeight = max(1, top - bottom)
        let availableWidth = max(1, screen.width - 2 * edgeInset)
        let width = appearance.position == .center ? min(availableWidth, 760) : appearance.position.isSide ? min(availableWidth, 392) : availableWidth
        let height = appearance.position.isSide ? availableHeight : min(availableHeight, appearance.displayMode == .list ? 560 : 372)
        switch appearance.position {
        case .bottom: return NSRect(x: screen.midX - width / 2, y: bottom, width: width, height: height)
        case .top: return NSRect(x: screen.midX - width / 2, y: top - height, width: width, height: height)
        case .left: return NSRect(x: screen.minX + edgeInset, y: bottom + (availableHeight - height) / 2, width: width, height: height)
        case .right: return NSRect(x: screen.maxX - edgeInset - width, y: bottom + (availableHeight - height) / 2, width: width, height: height)
        case .center: return NSRect(x: screen.midX - width / 2, y: bottom + (availableHeight - height) / 2, width: width, height: height)
        }
    }

    static func offscreenFrame(for frame: NSRect, screen: NSRect, position: ShelfPosition = .bottom) -> NSRect {
        var result = frame
        switch position {
        case .bottom: result.origin.y = screen.minY - frame.height - 12
        case .top: result.origin.y = screen.maxY + 12
        case .left: result.origin.x = screen.minX - frame.width - 12
        case .right: result.origin.x = screen.maxX + 12
        case .center: result.origin.y -= 16
        }
        return result
    }
}
