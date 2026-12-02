import AppKit
import SwiftUI

/// Fixed-layout display surface. SwiftUI keeps the existing gestures, drag
/// sources and shared menus, without measuring text/icon stacks while scrolling.
struct NativeFileTile: NSViewRepresentable {
    let style: IconGridStyle
    let item: FileItem
    let selected: Bool
    let badge: NSImage?
    var isCut: Bool = false
    var folderCovers = false
    func makeNSView(context: Context) -> NativeFileTileView { NativeFileTileView(frame: .zero, style: style) }
    func updateNSView(_ view: NativeFileTileView, context: Context) {
        view.configure(item: item, selected: selected, badge: badge, isCut: isCut, folderCovers: folderCovers)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NativeFileTileView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? style.columnPitch - 10, height: style.pitch - 10)
    }
    static func dismantleNSView(_ view: NativeFileTileView, coordinator: ()) { view.cancelImage() }
}

final class NativeFileTileView: NSView {
    private static let cutSymbol: NSImage? = {
        guard let symbol = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) else { return nil }
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: .pi / 2)
            symbol.draw(in: NSRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }()
    private let style: IconGridStyle
    private let previewSurface = NSView()
    private let icon = NSImageView()
    private let badge = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var item: FileItem?
    private var selected = false
    private var hovering = false
    private var isCut = false
    private var usesFolderCover = false
    private var hasBadge = false
    private var hasThumbnail = false
    private var hiddenDragSourceID: String?
    private var imageTask: Task<Void, Never>?

    override var isFlipped: Bool { true }
    // Gestures, context menus and drags belong to the surrounding SwiftUI tile.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(frame: NSRect, style: IconGridStyle = .icons) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = style == .cards ? 9 : 6
        layer?.cornerCurve = style == .cards ? .continuous : .circular
        previewSurface.isHidden = style == .icons
        previewSurface.wantsLayer = true
        previewSurface.layer?.cornerRadius = 6
        icon.imageScaling = .scaleProportionallyUpOrDown
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 9
        badge.layer?.borderWidth = 0.75
        name.font = style == .cards ? .systemFont(ofSize: 12, weight: .medium) : .systemFont(ofSize: 11)
        name.maximumNumberOfLines = 2
        name.cell?.wraps = true
        name.cell?.usesSingleLineMode = false
        name.lineBreakMode = style == .cards ? .byWordWrapping : .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = style == .cards
        detail.font = .systemFont(ofSize: 10)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        for label in [name, detail] {
            label.alignment = style == .cards ? .natural : .center
            label.isSelectable = false
        }
        for child in [previewSurface, icon, badge, name, detail] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { imageTask?.cancel() }
    func cancelImage() { imageTask?.cancel(); imageTask = nil }

    func configure(item: FileItem, selected: Bool, badge: NSImage?, isCut: Bool = false, folderCovers: Bool = false) {
        let cover = folderCovers && style == .cards && item.isDirectory && !item.isBundle && !item.isSymlink
        let changed = self.item != item || usesFolderCover != cover
        usesFolderCover = cover
        if self.item?.id != item.id {
            hiddenDragSourceID = DragPreviewGeometry.shared.isDraggingSource(item.id) ? item.id : nil
            if hiddenDragSourceID != nil { DragPreviewGeometry.shared.registerHiddenSource(self, for: item.id) }
        }
        if self.isCut != isCut { needsLayout = true }
        self.item = item
        self.selected = selected
        self.isCut = isCut
        hasBadge = badge != nil
        name.stringValue = item.name
        detail.stringValue = item.isContainer ? item.typeDescription : item.sizeText
        self.badge.image = isCut ? Self.cutSymbol : badge
        self.badge.contentTintColor = isCut ? .labelColor : nil
        updateSourceVisibility()
        updateColors()
        guard changed else { return }
        hovering = false
        hasThumbnail = false
        needsLayout = true
        toolTip = item.name
        updateColors()
        cancelImage()
        if item.isContainer {
            icon.contentTintColor = nil
            icon.image = FileIconService.folderPlaceholder
        } else {
            icon.image = NSImage(systemSymbolName: item.category.symbol, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
        }
        guard !AndroidURL.isAndroid(item.url) else { return }
        let previewSize: CGFloat = style == .cards ? 128 : 44
        imageTask = Task { @MainActor [weak self] in
            let version = "\(item.modified?.timeIntervalSince1970 ?? 0)|\(item.size ?? 0)"
            var image: NSImage?
            if cover, let source = await FolderCoverSource.shared.firstImage(in: item.url), !Task.isCancelled {
                image = await ThumbnailService.shared.thumbnail(for: source.url, size: previewSize, version: source.version).image
            } else if item.supportsThumbnail {
                image = await ThumbnailService.shared.thumbnail(for: item.url, size: previewSize, version: version).image
            }
            guard !Task.isCancelled else { return }
            let isThumbnail = image != nil
            if image == nil {
                image = await FileIconService.shared.thumbnail(for: item.url, size: 44, version: version).image
            }
            guard !Task.isCancelled, let self, self.item == item else { return }
            if let image {
                self.icon.contentTintColor = nil
                self.icon.image = image
                self.hasThumbnail = isThumbnail
                self.needsLayout = true
            }
        }
    }

    func represents(_ id: String) -> Bool { item?.id == id }
    var dragPreviewImage: NSImage? { icon.image }
    var representedID: String? { item?.id }
    var iconFrameInWindow: NSRect { icon.convert(icon.bounds, to: nil) }

    func setDragSourceHidden(_ hidden: Bool, for id: String) {
        guard item?.id == id else { return }
        hiddenDragSourceID = hidden ? id : nil
        updateSourceVisibility()
    }

    private func updateSourceVisibility() {
        let hidden = hiddenDragSourceID != nil && hiddenDragSourceID == item?.id
        icon.isHidden = hidden
        badge.isHidden = hidden || (!isCut && !hasBadge)
    }

    override func layout() {
        super.layout()
        if style == .icons {
            icon.frame = NSRect(x: (bounds.width - 44) / 2, y: 6, width: 44, height: 44)
            let badgeSize: CGFloat = isCut ? 16 : 18
            badge.frame = NSRect(x: icon.frame.maxX - badgeSize + 3, y: icon.frame.maxY - badgeSize + 3,
                                 width: badgeSize, height: badgeSize)
            name.frame = NSRect(x: 8, y: 54, width: max(0, bounds.width - 16), height: FileItem.tileNameAreaHeight)
            detail.frame = NSRect(x: 8, y: 88, width: max(0, bounds.width - 16), height: 12)
            return
        }
        let surface = NSRect(x: 5, y: 5, width: max(0, bounds.width - 10), height: max(0, bounds.height - 57))
        previewSurface.frame = surface
        var size = NSSize(width: 48, height: 48)
        if hasThumbnail, let image = icon.image, image.size.width > 0, image.size.height > 0 {
            let scale = min((surface.width - 2) / image.size.width, (surface.height - 2) / image.size.height)
            size = NSSize(width: image.size.width * max(0, scale), height: image.size.height * max(0, scale))
        }
        icon.frame = NSRect(x: surface.midX - size.width / 2, y: surface.midY - size.height / 2,
                            width: size.width, height: size.height)
        let badgeSize: CGFloat = isCut ? 16 : 18
        badge.frame = NSRect(x: min(surface.maxX - badgeSize, icon.frame.maxX - badgeSize + 3), y: min(surface.maxY - badgeSize, icon.frame.maxY - badgeSize + 3),
                             width: badgeSize, height: badgeSize)
        name.frame = NSRect(x: 9, y: surface.maxY + 5, width: max(0, bounds.width - 18), height: FileItem.tileNameAreaHeight)
        detail.frame = NSRect(x: 9, y: bounds.height - 17, width: max(0, bounds.width - 18), height: 13)
    }
    // The grid owns hover tracking: recycled/moving tiles do not reliably receive
    // matching mouseExited events when the pointer stays still during scrolling.
    func setHovering(_ hovering: Bool) {
        guard self.hovering != hovering else { return }
        self.hovering = hovering
        updateColors()
    }
    func setMarqueeSelected(_ selected: Bool) {
        guard self.selected != selected else { return }
        self.selected = selected
        updateColors()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }
    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if style == .cards {
                layer?.backgroundColor = (selected ? NSColor.controlAccentColor.withAlphaComponent(0.12)
                    : NSColor.controlBackgroundColor).cgColor
                layer?.borderWidth = selected ? 1.5 : 0.75
                layer?.borderColor = (selected ? NSColor.controlAccentColor : NSColor.separatorColor.withAlphaComponent(hovering ? 0.6 : 0.24)).cgColor
                previewSurface.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(hovering ? 0.07 : 0.04).cgColor
            } else {
                layer?.backgroundColor = (selected ? NSColor.controlAccentColor.withAlphaComponent(0.18)
                    : hovering ? NSColor.separatorColor.withAlphaComponent(0.12) : .clear).cgColor
                layer?.borderWidth = selected ? 1 : 0
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.5).cgColor
            }
            badge.layer?.backgroundColor = isCut ? NSColor.clear.cgColor : NSColor.controlBackgroundColor.cgColor
            badge.layer?.borderColor = isCut ? NSColor.clear.cgColor : NSColor.controlBackgroundColor.cgColor
        }
    }
}
