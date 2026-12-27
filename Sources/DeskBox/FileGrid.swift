import AppKit
import DeskBoxCore
import UniformTypeIdentifiers

/// Share ordinary document icons across boxes. Custom icons, application aliases
/// and packages keep their own Finder image.
@MainActor
private final class IconStore {
    static let shared = IconStore()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 128
        cache.totalCostLimit = 5 * 1024 * 1024
    }

    func icon(_ url: URL, size: IconSize) -> NSImage {
        let info = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isAliasFileKey,
            .contentTypeKey, .customIconKey, .contentModificationDateKey, .fileIdentifierKey,
        ])
        let type = info?.contentType
        let standard =
            info?.isRegularFile == true && info?.isAliasFile == false && info?.customIcon == nil
            && type != nil && type?.isDynamic == false && type?.conforms(to: .executable) == false
        let sourceKey: String
        if standard, let type {
            sourceKey = "type:" + type.identifier
        } else {
            let timestamp = info?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            sourceKey = "file:\(url.path):\(info?.fileIdentifier ?? 0):\(timestamp)"
        }
        let key = size.rawValue + sourceKey
        if let cached = cache.object(forKey: key as NSString) { return cached }
        let image: NSImage
        if standard, let type {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        let pixels = Int(size.points * 2)
        let tile = Self.thumbnail(image, pixels: pixels)
        cache.setObject(tile, forKey: key as NSString, cost: pixels * pixels * 4)
        return tile
    }

    private static func thumbnail(_ image: NSImage, pixels: Int) -> NSImage {
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(
            in: CGRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: pixels / 2, height: pixels / 2)
        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }
}

private final class FileCell: NSCollectionViewItem {
    let icon = NSImageView()
    let caption = NSTextField(labelWithString: "")
    override func loadView() {
        view = NSView(frame: CGRect(x: 0, y: 0, width: 76, height: 80))
        icon.imageScaling = .scaleProportionallyUpOrDown
        caption.font = .systemFont(ofSize: 11, weight: .medium)
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        caption.usesSingleLineMode = true
        view.canDrawSubviewsIntoLayer = true
        view.addSubview(icon)
        view.addSubview(caption)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let side = icon.image?.size.width ?? 48
        icon.frame = CGRect(x: (view.bounds.width - side) / 2, y: 26, width: side, height: side)
        let width = min(caption.intrinsicContentSize.width + 6, view.bounds.width)
        caption.frame = CGRect(x: (view.bounds.width - width) / 2, y: 5, width: width, height: 17)
    }

    override var isSelected: Bool { didSet { updateColors() } }
    var clear = false
    override func viewWillAppear() {
        super.viewWillAppear()
        if let grid = (collectionView as? FileCollection)?.grid {
            clear = grid.clear
            if let list = collectionView, let index = list.indexPath(for: self)?.item {
                grid.refreshIcon(self, at: index)
            }
            updateColors()
        }
    }

    func updateColors() {
        caption.drawsBackground = isSelected || clear
        caption.backgroundColor =
            isSelected ? .selectedContentBackgroundColor : .black.withAlphaComponent(0.45)
        caption.textColor = isSelected || clear ? .white : .labelColor
    }
}

private final class InsertionLine: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class FileCollection: NSCollectionView {
    private let marker = InsertionLine()

    private func boundary(_ sender: NSDraggingInfo) -> Int? {
        guard sender.draggingSource as? NSCollectionView === self else { return nil }
        let p = convert(sender.draggingLocation, from: nil)
        let items = visibleItems().compactMap { item -> (Int, CGRect)? in
            guard let index = indexPath(for: item)?.item else { return nil }
            return (index, item.view.frame)
        }
        // Prefer the row containing the pointer, then the closest horizontal tile.
        func distance(_ frame: CGRect) -> CGFloat {
            abs(frame.midY - p.y) * 10000 + abs(frame.midX - p.x)
        }
        guard let (index, frame) = items.min(by: { distance($0.1) < distance($1.1) }) else { return nil }
        let after = p.y >= frame.maxY || (p.y >= frame.minY && p.x >= frame.midX)
        if marker.superview == nil {
            marker.wantsLayer = true
            marker.layer?.cornerRadius = 1.5
            marker.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            addSubview(marker, positioned: .above, relativeTo: nil)
        }
        marker.frame = CGRect(
            x: after ? frame.maxX + 2 : frame.minX - 5, y: frame.minY + 6, width: 3, height: frame.height - 12
        )
        return index + (after ? 1 : 0)
    }

    private func clearDrag() {
        marker.removeFromSuperview()
        grid?.owner?.view.highlight(false)
    }

    weak var grid: FileGrid?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func itemIndex(_ event: NSEvent) -> Int? {
        indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let i = itemIndex(event) {
            grid?.open(i)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        grid?.owner?.menu(item: itemIndex(event).flatMap { grid?.urls[$0] })
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        grid?.validate(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource as? NSCollectionView === self {
            // The app's current event may belong to another window, or have no mouse location.
            if let window,
                let event = NSEvent.mouseEvent(
                    with: .leftMouseDragged, location: sender.draggingLocation, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                )
            {
                _ = autoscroll(with: event)
            }
            _ = boundary(sender)
        }
        return grid?.operation ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrag() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearDrag() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrag() }
        let at = boundary(sender)
        return grid?.accept(sender, at: at) ?? false
    }
}

@MainActor
final class FileGrid: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    weak var owner: BoxController?
    private let collection = FileCollection()
    let scroll = NSScrollView()
    private let flow = NSCollectionViewFlowLayout()
    private let id = NSUserInterfaceItemIdentifier("file")
    var clear = false {
        didSet {
            guard oldValue != clear else { return }
            for case let cell as FileCell in collection.visibleItems() {
                cell.clear = clear
                cell.updateColors()
            }
        }
    }
    var urls: [URL] = []
    var operation: NSDragOperation = []

    override init() {
        super.init()
        flow.minimumInteritemSpacing = 8
        flow.minimumLineSpacing = 0
        flow.sectionInset = NSEdgeInsets(top: 0, left: 12, bottom: 6, right: 12)
        collection.collectionViewLayout = flow
        collection.backgroundColors = [.clear]
        collection.grid = self
        collection.dataSource = self
        collection.delegate = self
        collection.register(FileCell.self, forItemWithIdentifier: id)
        collection.registerForDraggedTypes([.fileURL])
        collection.isSelectable = true
        collection.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        collection.setDraggingSourceOperationMask(.move, forLocal: true)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = collection
    }

    private var icons: IconSize { owner?.box.iconSize ?? .medium }

    fileprivate func refreshIcon(_ cell: FileCell, at index: Int) {
        guard urls.indices.contains(index), cell.icon.image?.size.width != icons.points else { return }
        cell.icon.image = IconStore.shared.icon(urls[index], size: icons)
        cell.view.needsLayout = true
    }

    func refreshIcons() {
        updateWidth()
        for case let cell as FileCell in collection.visibleItems() {
            guard let index = collection.indexPath(for: cell)?.item else { continue }
            refreshIcon(cell, at: index)
        }
        collection.collectionViewLayout?.invalidateLayout()
    }

    func updateWidth() {
        let width = scroll.contentSize.width
        guard width > 24 else { return }
        let n = CGFloat(Layout.columns(width: width, icons: icons))
        let size = CGSize(width: floor((width - 24 - 8 * (n - 1)) / n), height: icons.rowHeight)
        if flow.itemSize != size {
            flow.itemSize = size
            flow.invalidateLayout()
        }
    }

    func setItems(_ items: [URL]) {
        defer { owner?.view.refreshHint() }
        guard urls != items else { return }
        let selected = Set(
            collection.selectionIndexPaths.compactMap { index in
                urls.indices.contains(index.item) ? urls[index.item] : nil
            })
        urls = items
        collection.reloadData()
        if !selected.isEmpty {
            collection.selectionIndexPaths = Set(
                items.enumerated().compactMap { i, url in
                    selected.contains(url) ? IndexPath(item: i, section: 0) : nil
                })
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        urls.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath)
        -> NSCollectionViewItem
    {
        let cell = collectionView.makeItem(withIdentifier: id, for: indexPath) as! FileCell
        let url = urls[indexPath.item]
        cell.icon.image = IconStore.shared.icon(url, size: icons)
        let name = FileManager.default.displayName(atPath: url.path)
        let isAlias = (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
        cell.caption.stringValue = isAlias && name.hasSuffix(" 替身") ? String(name.dropLast(3)) : name
        cell.view.toolTip = url.lastPathComponent
        cell.view.setAccessibilityLabel(name)
        cell.clear = clear
        cell.updateColors()
        cell.view.needsLayout = true
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath)
        -> NSPasteboardWriting?
    {
        urls[indexPath.item] as NSURL
    }

    func open(_ i: Int) {
        let url = urls[i]
        do {
            let app =
                try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true
                ? try URL(resolvingAliasFileAt: url, options: [.withoutUI]) : url
            if !NSWorkspace.shared.open(app) { throw BoxError("无法打开，请检查文件是否已移动。") }
        } catch { owner?.alert(error) }
    }

    func validate(_ sender: NSDraggingInfo) -> NSDragOperation {
        operation = []
        guard let owner, !owner.box.isCollapsed, owner.folder != nil, !owner.busy else { return [] }
        if sender.draggingSource as? NSCollectionView === collection {
            operation = .move
            return operation
        }
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return [] }
        let apps = urls.filter { $0.pathExtension.lowercased() == "app" }.count
        let count = urls.count - apps
        let mask = sender.draggingSourceOperationMask
        if count > 0 {
            guard mask.contains(.move) else { return [] }
            operation = .move
        } else {
            operation = mask.contains(.link) ? .link : mask.intersection(.copy)
        }
        if !operation.isEmpty {
            let parts = [count > 0 ? "移动 \(count) 个文件" : nil, apps > 0 ? "添加 \(apps) 个应用替身" : nil]
            owner.view.highlight(true, text: parts.compactMap { $0 }.joined(separator: " · "))
        }
        return operation
    }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    func accept(_ sender: NSDraggingInfo, at index: Int?) -> Bool {
        guard let owner else { return false }
        defer { owner.view.highlight(false) }
        guard !validate(sender).isEmpty else { return false }
        let dragged = fileURLs(sender)
        if sender.draggingSource as? NSCollectionView === collection {
            guard let first = dragged.first, let old = urls.firstIndex(of: first) else { return false }
            guard let index, let new = Layout.destination(from: old, before: index, count: urls.count) else {
                return false
            }
            if old == new { return true }
            let item = urls.remove(at: old)
            urls.insert(item, at: new)
            collection.reloadData()
            collection.selectionIndexPaths = [IndexPath(item: new, section: 0)]
            owner.saveOrder()
        } else {
            owner.receive(dragged)
        }
        return true
    }
}
