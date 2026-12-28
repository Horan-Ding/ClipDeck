import AppKit
import SwiftUI

enum ShelfPalette {
    static let accent = Color(red: 0.12, green: 0.46, blue: 0.40)
    static let boardColors: [Color] = [.pink, .orange, .green, .blue, .purple, .teal]
    static func color(for clip: Clip) -> Color {
        switch clip.kind {
        case .image: Color(red: 0.25, green: 0.48, blue: 0.68)
        case .link: accent
        case .file: Color(red: 0.71, green: 0.43, blue: 0.20)
        case .color: Color(red: 0.53, green: 0.37, blue: 0.63)
        case .text: Color(red: 0.42, green: 0.46, blue: 0.62)
        }
    }
}

struct ShelfView: View {
    @Bindable var controller: AppController
    @State private var creatingBoard = false
    @State private var boardName = ""
    @State private var renamingBoard: Pinboard?
    @State private var renamedBoardName = ""
    @State private var dropBoardID: String?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            search.padding(.horizontal, 16).frame(height: 32)
            categories.frame(height: 34)
            if !controller.store.ready {
                ProgressView("正在打开剪贴板…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if controller.visibleClips.isEmpty {
                emptyState
            } else {
                items
            }
            footer.frame(height: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: ShelfLayout.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ShelfLayout.cornerRadius).strokeBorder(.primary.opacity(0.07), lineWidth: 0.75))
        .tint(ShelfPalette.accent)
        .onReceive(NotificationCenter.default.publisher(for: .createShelfBoard)) { _ in
            if controller.requirePaidFeature() { creatingBoard = true }
        }
        .onChange(of: controller.query) { _, _ in controller.resetSelection() }
        .onChange(of: controller.visibleClips.map(\.id)) { _, _ in
            controller.selection.reconcile(with: controller.visibleClips.map(\.id))
        }
        .onChange(of: controller.store.ready) { _, ready in if ready { controller.scheduleRecognition() } }
        .onChange(of: controller.store.boards.map(\.id)) { _, _ in
            if !controller.tabs.contains(controller.filter) { controller.switchFilter(.history) }
        }
        .alert("新建分类", isPresented: $creatingBoard) {
            TextField("分类名称", text: $boardName)
            Button("取消", role: .cancel) { boardName = "" }
            Button("创建") {
                if let id = controller.store.addBoard(name: boardName) { controller.switchFilter(.board(id)) }
                boardName = ""
            }
        }
        .alert(AppBrand.name, isPresented: Binding(get: { controller.store.errorMessage != nil }, set: { if !$0 { controller.store.errorMessage = nil } })) {
            Button("好") { controller.store.errorMessage = nil }
        } message: { Text(controller.store.errorMessage ?? "") }
        .alert("重命名分类", isPresented: Binding(get: { renamingBoard != nil }, set: { if !$0 { renamingBoard = nil } })) {
            TextField("分类名称", text: $renamedBoardName)
            Button("取消", role: .cancel) { renamingBoard = nil }
            Button("保存") {
                if let board = renamingBoard { controller.store.updateBoard(board, name: renamedBoardName) }
                renamingBoard = nil
            }
        }
        .accessibilityIdentifier("clipboardShelf")
    }

    private var toolbar: some View {
        HStack(spacing: controller.shelfAppearance.position.isSide ? 6 : 10) {
            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white).frame(width: 27, height: 27)
                .background(ShelfPalette.accent, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text(AppBrand.name).font(.system(size: controller.shelfAppearance.position.isSide ? 13 : 14, weight: .semibold, design: .rounded)).lineLimit(1)
            Spacer(minLength: 6)
            if controller.commerce.enabled {
                Button { controller.openPurchase() } label: {
                    Text(controller.commerce.state == .purchased ? L10n.tr("已解锁") : controller.commerce.statusText)
                        .font(.system(size: 10, weight: .medium)).lineLimit(1)
                }.help("试用与购买").accessibilityIdentifier("commerce.shelfStatus")
            }
            ShelfAppearanceControls(controller: controller)
            Menu {
                Button("设置…") { controller.openSettings() }
                Button("粘贴栈") { controller.toggleStack() }
                Button("新建分类…") { if controller.requirePaidFeature() { creatingBoard = true } }
                Divider()
                Text(controller.recordingStatus)
                Button("收起界面") { controller.hideShelf() }
            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 26) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("更多操作")
        }
        .buttonStyle(.plain).padding(.horizontal, controller.shelfAppearance.position.isSide ? 12 : 16).frame(height: 48)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Button { controller.focusSearch(true) } label: { Image(systemName: "magnifyingglass") }
                .foregroundStyle(.secondary).accessibilityLabel("搜索剪贴板")
            ShelfSearchField(controller: controller).frame(height: 20)
            if !controller.query.isEmpty {
                Button { controller.query = ""; controller.focusSearch(false) } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary).accessibilityLabel("清除搜索")
            } else { Text("⌘F").font(.system(size: 10)).foregroundStyle(.tertiary) }
            Button { controller.showSearchFilters.toggle() } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(controller.searchScope.isEmpty ? Color.secondary : ShelfPalette.accent)
            }
            .accessibilityLabel("搜索筛选").help("筛选 · 再次按 ⌘F")
            .popover(isPresented: $controller.showSearchFilters) { SearchFiltersView(controller: controller) }
        }
        .buttonStyle(.plain).font(.system(size: 12)).padding(.horizontal, 10).frame(height: 30)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }

    private var categories: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    filterButton(L10n.tr("历史"), symbol: "clock", filter: .history)
                    filterButton(L10n.tr("收藏"), symbol: "pin", filter: .favorites)
                    filterButton(L10n.tr("图片"), symbol: "photo", filter: .images)
                    ForEach(controller.store.boards) { board in boardButton(board) }
                    Button { if controller.requirePaidFeature() { creatingBoard = true } } label: { Image(systemName: "plus").frame(width: 24, height: 25) }
                        .help("新建分类 · ⇧⌘N").accessibilityLabel("新建分类")
                }.padding(.horizontal, 16).background(ShelfScrollChrome())
            }
            .buttonStyle(.plain).scrollIndicators(.hidden)
            .onChange(of: controller.filter) { _, value in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(value, anchor: .center) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Circle().fill(controller.paused ? Color.orange : Color.secondary.opacity(0.5)).frame(width: 4, height: 4)
            Text(controller.toast ?? controller.store.syncStatus).lineLimit(1)
            Spacer(minLength: 4)
            if !controller.shelfAppearance.position.isSide {
                let arrows = controller.shelfAppearance.usesVerticalNavigation ? "↑ ↓" : "← →"
                Text(L10n.fmt("%@ 选择  ·  ↩ 复制  ·  esc 收起", arrows))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
            }
            Text(controller.selectedClips.count > 1 ? L10n.fmt("已选 %lld 项", controller.selectedClips.count) : L10n.fmt("%lld 项", controller.visibleClips.count))
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 18)
    }

    private func filterButton(_ title: String, symbol: String, filter: ClipFilter, color: Color = .primary) -> some View {
        Button { controller.switchFilter(filter) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: symbol == "circle.fill" ? 10 : 13)).foregroundStyle(color)
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).padding(.vertical, 5)
            .background(controller.filter == filter ? ShelfPalette.accent.opacity(0.11) : .clear, in: Capsule())
        }
        .id(filter)
        .accessibilityValue(controller.filter == filter ? L10n.tr("当前分类") : "")
    }

    private func boardButton(_ board: Pinboard) -> some View {
        filterButton(board.name, symbol: "circle.fill", filter: .board(board.id),
                     color: ShelfPalette.boardColors[abs(board.colorIndex) % ShelfPalette.boardColors.count])
            .background(dropBoardID == board.id ? Color.accentColor.opacity(0.16) : .clear, in: Capsule())
            .onDrag { controller.boardDragProvider(board) }
            .onDrop(of: [ClipboardCapture.clipDragType, ClipboardCapture.boardDragType],
                    isTargeted: Binding(get: { dropBoardID == board.id }, set: { dropBoardID = $0 ? board.id : nil })) { providers in
                controller.acceptDrop(providers, on: board)
            }
            .contextMenu {
                Button("重命名…") { renamedBoardName = board.name; renamingBoard = board }
                Menu("颜色") {
                    ForEach(Array(["粉色", "橙色", "绿色", "蓝色", "紫色", "青色"].enumerated()), id: \.offset) { index, name in
                        Button {
                            controller.store.updateBoard(board, colorIndex: index)
                        } label: { Label(L10n.tr(name), systemImage: board.colorIndex == index ? "checkmark.circle.fill" : "circle.fill") }
                    }
                }
                Button("向左移动") { controller.store.moveBoard(board, direction: -1) }
                    .disabled(controller.store.boards.first?.id == board.id)
                Button("向右移动") { controller.store.moveBoard(board, direction: 1) }
                    .disabled(controller.store.boards.last?.id == board.id)
                Divider()
                Button("删除分类…", role: .destructive) { controller.deleteBoard(board) }
            }
    }

    private enum ItemScrollAnchor { case start }

    private var items: some View {
        ScrollViewReader { proxy in
            ScrollView(controller.shelfAppearance.usesVerticalNavigation ? .vertical : .horizontal) {
                if controller.shelfAppearance.usesVerticalNavigation {
                    LazyVStack(spacing: controller.shelfAppearance.displayMode == .cards ? 12 : 6) {
                        ForEach(Array(controller.visibleClips.enumerated()), id: \.element.id) { index, clip in
                            item(clip, index: index)
                                .frame(height: controller.shelfAppearance.displayMode == .cards ? ShelfLayout.cardSize : 68)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(ShelfScrollChrome())
                    .id(ItemScrollAnchor.start)
                } else {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(controller.visibleClips.enumerated()), id: \.element.id) { index, clip in
                            item(clip, index: index).frame(width: ShelfLayout.cardWidth, height: ShelfLayout.cardSize)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(ShelfScrollChrome())
                    .id(ItemScrollAnchor.start)
                }
            }
            .scrollIndicators(.hidden).frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: controller.selectedID) { _, value in
                if let value { withAnimation(.easeOut(duration: 0.14)) { proxy.scrollTo(value, anchor: .center) } }
            }
            .onChange(of: controller.copyScrollRevision) { _, _ in
                guard let id = controller.lastCopiedClipID, controller.visibleClips.contains(where: { $0.id == id }) else { return }
                if id == controller.visibleClips.first?.id {
                    proxy.scrollTo(ItemScrollAnchor.start, anchor: .topLeading)
                } else {
                    proxy.scrollTo(id, anchor: controller.shelfAppearance.usesVerticalNavigation ? .top : .leading)
                }
            }
            .onChange(of: controller.filter) { _, _ in
                proxy.scrollTo(ItemScrollAnchor.start, anchor: .topLeading)
            }
            .onChange(of: controller.shelfAppearance.layoutKey) { _, _ in
                if let selected = controller.selectedID { proxy.scrollTo(selected, anchor: .center) }
            }
        }
    }

    private func item(_ clip: Clip, index: Int) -> some View {
        let selected = controller.selection.ids.contains(clip.id) || (controller.selection.ids.isEmpty && controller.selectedClip?.id == clip.id)
        let select = { controller.choose(clip, modifiers: NSApp.currentEvent?.modifierFlags ?? []) }
        let loadListPreview = { controller.store.payload(for: clip).flatMap(RichTextContent.listPreview) }
        return Group {
            if controller.shelfAppearance.displayMode == .cards {
                ClipCard(clip: clip, index: index, selected: selected, select: select,
                         copyAndClose: { controller.copySelectionAndDismiss([clip]) }, rename: { controller.renameClip(clip) },
                         searchQuery: controller.query, quickSymbol: controller.bindings.quickModifier.symbol,
                         showQuickShortcut: controller.quickModifierHeld, loadListPreview: loadListPreview)
            } else {
                ClipListRow(clip: clip, index: index, selected: selected, select: select,
                            copyAndClose: { controller.copySelectionAndDismiss([clip]) }, rename: { controller.renameClip(clip) },
                            quickSymbol: controller.bindings.quickModifier.symbol, showQuickShortcut: controller.quickModifierHeld, loadListPreview: loadListPreview)
            }
        }
        .id(clip.id)
        .contextMenu { contextMenu(for: clip) }
        .onDrag { controller.dragProvider(for: clip) }
        .onDrop(of: [ClipboardCapture.clipDragType], isTargeted: nil) { providers in controller.acceptCardDrop(providers, before: clip) }
    }

    @ViewBuilder private func contextMenu(for clip: Clip) -> some View {
        let selected = controller.selectionForContext(clip)
        let multiple = selected.count > 1
        Button("复制并收起") { controller.copySelectionAndDismiss([clip]) }
            .disabled(multiple)
        Button(multiple ? L10n.fmt("复制 %lld 项", selected.count) : L10n.tr("复制")) { controller.copySelection(selected) }
        if !clip.text.isEmpty {
            Button("复制为纯文本") { controller.copySelection(selected, plainText: true) }
            Button("复制纯文本并收起") { controller.copySelectionAndDismiss([clip], plainText: true) }.disabled(multiple)
        }
        Button("预览") { controller.preview(clip) }
        Button("重命名…") { controller.renameClip(clip) }.disabled(multiple)
        Button("编辑…") { controller.openEditor(clip) }.disabled(multiple || clip.kind == .file)
        if clip.kind == .image {
            Button("向左旋转") { controller.rotateImage(clip, clockwise: false) }.disabled(multiple)
            Button("向右旋转") { controller.rotateImage(clip, clockwise: true) }.disabled(multiple)
            Button("复制图片文字") { controller.copyImageText(clip) }.disabled(clip.recognizedText.isEmpty || multiple)
        }
        Divider()
        Button(L10n.tr(selected.allSatisfy(\.pinned) ? "取消收藏" : "收藏")) {
            controller.store.setPinned(selected, pinned: !selected.allSatisfy(\.pinned))
        }
        if !controller.store.boards.isEmpty {
            Menu("分类") {
                ForEach(controller.store.boards) { board in
                    Button {
                        controller.store.setBoard(selected, boardID: board.id,
                                                  included: !selected.allSatisfy { $0.boardIDs.contains(board.id) })
                    } label: {
                        if selected.allSatisfy({ $0.boardIDs.contains(board.id) }) { Label(board.name, systemImage: "checkmark") }
                        else { Text(board.name) }
                    }
                }
            }
        }
        Divider()
        Button(multiple ? L10n.fmt("删除 %lld 项", selected.count) : L10n.tr("删除"), role: .destructive) { controller.deleteSelection(selected) }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: controller.query.isEmpty ? "rectangle.on.rectangle" : "magnifyingglass")
                .font(.system(size: 32, weight: .ultraLight)).foregroundStyle(.secondary)
            Text(emptyMessage.title)
                .font(.system(size: 15, weight: .medium))
            Text(emptyMessage.detail)
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyMessage: (title: String, detail: String) {
        if !controller.query.isEmpty { return (L10n.tr("没有找到相关内容"), L10n.tr("试试内容、应用名称或内容类型。")) }
        switch controller.filter {
        case .history: return (L10n.tr("复制一点灵感，从这里开始"), L10n.tr("文字、链接和图片，会自动留在这里。"))
        case .favorites: return (L10n.tr("让常用内容触手可及"), L10n.tr("右键一张卡片，选择「收藏」。"))
        case .images: return (L10n.tr("这里会留下你喜欢的画面"), L10n.tr("复制一张图片，或把截图复制到剪贴板。"))
        case .board: return (L10n.tr("这个分类还没有内容"), L10n.tr("从剪贴板右键卡片，通过「分类」加入这里。"))
        }
    }

}

struct ShelfAppearanceControls: View {
    let controller: AppController
    @State private var showGlassControls = false
    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 2) {
                ForEach(ShelfDisplayMode.allCases) { mode in
                    Button { controller.setShelfDisplayMode(mode) } label: {
                        Image(systemName: mode.symbol).font(.system(size: 12)).frame(width: 26, height: 25)
                            .foregroundStyle(controller.shelfAppearance.displayMode == mode ? ShelfPalette.accent : .secondary)
                            .background(controller.shelfAppearance.displayMode == mode ? Color(nsColor: .controlBackgroundColor) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel(L10n.fmt("%@视图", mode.title))
                    .accessibilityValue(controller.shelfAppearance.displayMode == mode ? L10n.tr("已选中") : "")
                    .help(L10n.fmt("%@视图", mode.title))
                }
            }.padding(2).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            Menu {
                ForEach(controller.shelfAppearance.availablePositions) { position in
                    Button { controller.setShelfPosition(position) } label: {
                        if position == controller.shelfAppearance.position { Label(position.title, systemImage: "checkmark") }
                        else { Label(position.title, systemImage: position.symbol) }
                    }
                }
            } label: { Image(systemName: controller.shelfAppearance.position.symbol).frame(width: 25, height: 27) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("面板位置").accessibilityValue(controller.shelfAppearance.position.title)
            .help(L10n.fmt("面板位置 · %@", controller.shelfAppearance.position.title))
            Button { showGlassControls.toggle() } label: {
                Image(systemName: "circle.lefthalf.filled").frame(width: 25, height: 27)
            }
            .accessibilityLabel("磨砂浓淡").help("磨砂浓淡")
            .popover(isPresented: $showGlassControls) {
                ShelfGlassControls(controller: controller).padding(18).frame(width: 280)
            }
        }.buttonStyle(.plain)
    }
}

struct ShelfGlassControls: View {
    let controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("磨砂浓淡").font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(Int((controller.shelfAppearance.glassStrength * 100).rounded()))%")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { controller.shelfAppearance.glassStrength },
                                  set: { controller.setShelfGlassStrength($0) }), in: 0...1)
                .accessibilityLabel("磨砂浓淡")
            HStack {
                Text("清透玻璃")
                Spacer()
                Text("更厚实")
            }.font(.system(size: 10)).foregroundStyle(.secondary)
            Text("从清透到厚实连续调节，文字和卡片保持清晰。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }.tint(ShelfPalette.accent)
    }
}

extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard [6, 8].contains(cleaned.count), let value = UInt64(cleaned, radix: 16) else { return nil }
        let rgb = cleaned.count == 8 ? value >> 8 : value
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: cleaned.count == 8 ? Double(value & 255) / 255 : 1)
    }
}
