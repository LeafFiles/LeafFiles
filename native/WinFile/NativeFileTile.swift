import AppKit
import SwiftUI

/// Fixed-layout display surface. SwiftUI keeps the existing gestures, drag
/// sources and shared menus, without measuring text/icon stacks while scrolling.
struct NativeFileTile: NSViewRepresentable {
    let model: BrowserModel
    let style: IconGridStyle
    let item: FileItem
    let selected: Bool
    let badge: NSImage?
    var isCut: Bool = false
    var folderCovers = false
    func makeNSView(context: Context) -> NativeFileTileView { NativeFileTileView(frame: .zero, style: style) }
    func updateNSView(_ view: NativeFileTileView, context: Context) {
        view.renameHost.configure(model: model, id: item.id)
        view.configure(item: item, selected: selected, badge: badge, isCut: isCut, folderCovers: folderCovers,
                       emphasized: context.environment.controlActiveState != .inactive,
                       increasedContrast: context.environment.colorSchemeContrast == .increased,
                       showsHoverHelp: context.environment.leafHoverHelpEnabled)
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
    let renameHost = InlineRenameHost()
    private var item: FileItem?
    private var selected = false
    private var emphasized = true
    private var increasedContrast = false
    private var hovering = false
    private var isCut = false
    private var usesFolderCover = false
    private var hasBadge = false
    private var hasThumbnail = false
    private var hiddenDragSourceID: String?
    private var imageTask: Task<Void, Never>?

    private var glyphSide: CGFloat { ((style.isCard ? 54 : 44) * style.density.scale).rounded() }
    override var isFlipped: Bool { true }
    // Gestures, context menus and drags belong to the surrounding SwiftUI tile.
    override func hitTest(_ point: NSPoint) -> NSView? { renameHost.hitTest(convert(point, from: superview)) }

    init(frame: NSRect, style: IconGridStyle = .icons) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = style.isCard ? 11 : 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        previewSurface.isHidden = !style.isCard
        previewSurface.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 9
        badge.layer?.borderWidth = 0.75
        let scale = style.density.scale
        name.font = .systemFont(ofSize: max(10, (12 * scale).rounded()), weight: style.isCard ? .semibold : .regular)
        name.maximumNumberOfLines = 2
        name.cell?.wraps = true
        name.cell?.usesSingleLineMode = false
        name.lineBreakMode = style.isCard ? .byWordWrapping : .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = style.isCard
        detail.font = .systemFont(ofSize: max(10, (NSFont.smallSystemFontSize * scale).rounded()))
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        for label in [name, detail] {
            label.alignment = style.isCard ? .natural : .center
            label.isSelectable = false
        }
        for child in [previewSurface, icon, badge, name, detail, renameHost] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { imageTask?.cancel() }
    func cancelImage() { imageTask?.cancel(); imageTask = nil }

    func configure(item: FileItem, selected: Bool, badge: NSImage?, isCut: Bool = false, folderCovers: Bool = false,
                   emphasized: Bool = true, increasedContrast: Bool = false, showsHoverHelp: Bool = true) {
        let cover = folderCovers && style.isCard && item.isDirectory && !item.isBundle && !item.isSymlink
        let changed = self.item != item || usesFolderCover != cover
        usesFolderCover = cover
        if self.item?.id != item.id {
            hiddenDragSourceID = DragPreviewGeometry.shared.isDraggingSource(item.id) ? item.id : nil
            if hiddenDragSourceID != nil { DragPreviewGeometry.shared.registerHiddenSource(self, for: item.id) }
        }
        if self.isCut != isCut { needsLayout = true }
        self.item = item
        self.selected = selected
        self.emphasized = emphasized
        self.increasedContrast = increasedContrast
        self.isCut = isCut
        hasBadge = badge != nil
        name.stringValue = item.name
        let hoverText = showsHoverHelp ? item.name : nil
        if toolTip != hoverText { toolTip = hoverText }
        detail.stringValue = item.isContainer ? item.typeDescription : item.sizeText
        self.badge.image = isCut ? Self.cutSymbol : badge
        self.badge.contentTintColor = isCut ? .labelColor : nil
        updateSourceVisibility()
        updateColors()
        guard changed else { return }
        hovering = false
        hasThumbnail = false
        needsLayout = true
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
        let glyphSize = glyphSide
        let previewSize = style.isCard ? (128 * style.density.scale).rounded() : glyphSize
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
                image = await FileIconService.shared.thumbnail(for: item.url, size: glyphSize, version: version).image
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
        let scale = style.density.scale
        let labelHeight = max(28, (32 * scale).rounded())
        let detailHeight = max(13, (15 * scale).rounded())
        let bottomInset = ((style.isCard ? 8 : 4) * scale).rounded()
        let detailTop = bounds.height - bottomInset - detailHeight
        let nameTop = detailTop - (2 * scale).rounded() - labelHeight
        let textInset: CGFloat = style.isCard ? (10 * scale).rounded() : 6
        let textWidth = max(0, bounds.width - 2 * textInset)
        name.frame = NSRect(x: textInset, y: nameTop, width: textWidth, height: labelHeight)
        renameHost.frame = name.frame
        detail.frame = NSRect(x: textInset, y: detailTop, width: textWidth, height: detailHeight)
        if !style.isCard {
            let side = glyphSide
            let iconTop = min((6 * scale).rounded(), nameTop - side - 2)
            icon.frame = NSRect(x: (bounds.width - side) / 2, y: iconTop, width: side, height: side)
            let badgeSize: CGFloat = isCut ? 16 : 18
            badge.frame = NSRect(x: icon.frame.maxX - badgeSize + 3, y: icon.frame.maxY - badgeSize + 3,
                                 width: badgeSize, height: badgeSize)
            return
        }
        let surface = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, nameTop - 7 * scale))
        previewSurface.frame = surface
        let displayArea = surface.insetBy(dx: 6 * scale, dy: 6 * scale)
        var size = NSSize(width: glyphSide, height: glyphSide)
        if hasThumbnail, let image = icon.image, image.size.width > 0, image.size.height > 0 {
            let scale = min(displayArea.width / image.size.width, displayArea.height / image.size.height)
            size = NSSize(width: image.size.width * max(0, scale), height: image.size.height * max(0, scale))
        }
        icon.frame = NSRect(x: surface.midX - size.width / 2, y: surface.midY - size.height / 2,
                            width: size.width, height: size.height)
        let badgeSize: CGFloat = isCut ? 16 : 18
        badge.frame = NSRect(x: min(surface.maxX - badgeSize, icon.frame.maxX - badgeSize + 3), y: min(surface.maxY - badgeSize, icon.frame.maxY - badgeSize + 3),
                             width: badgeSize, height: badgeSize)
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
            let selection = emphasized ? NSColor.controlAccentColor : .secondaryLabelColor
            if style.isCard {
                layer?.backgroundColor = (selected ? selection.withAlphaComponent(0.12) : .controlBackgroundColor).cgColor
                layer?.borderWidth = selected ? (increasedContrast ? 2 : 1.5) : 1
                let edge = increasedContrast || hovering ? NSColor.secondaryLabelColor : .separatorColor
                layer?.borderColor = (selected ? selection : edge).cgColor
                previewSurface.layer?.backgroundColor = (selected ? NSColor.clear : .windowBackgroundColor).cgColor
            } else {
                layer?.backgroundColor = (selected ? selection.withAlphaComponent(0.18)
                    : hovering ? NSColor.labelColor.withAlphaComponent(0.07) : .clear).cgColor
                layer?.borderWidth = selected ? (increasedContrast ? 2 : 1) : (hovering && increasedContrast ? 1 : 0)
                layer?.borderColor = (selected ? selection.withAlphaComponent(increasedContrast ? 1 : 0.5) : .secondaryLabelColor).cgColor
            }
            badge.layer?.backgroundColor = isCut ? NSColor.clear.cgColor : NSColor.controlBackgroundColor.cgColor
            badge.layer?.borderColor = isCut ? NSColor.clear.cgColor : NSColor.controlBackgroundColor.cgColor
        }
    }
}
