import AppKit
import CoreGraphics
import ScreenCaptureKit
import PlatformContracts

// MARK: - Live Mouse-Following Display Highlight Picker

private final class DisplayOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class DisplayHighlightView: NSView {
    let displayID: UInt32
    let displayName: String
    let pixelWidth: Int
    let pixelHeight: Int
    let multiDisplay: Bool
    let hideShortcuts: Bool
    var isHighlighted = false {
        didSet {
            if oldValue != isHighlighted { needsDisplay = true }
        }
    }
    var onHover: (() -> Void)?
    var onSelect: (() -> Void)?
    var onCancel: (() -> Void)?
    private var tracking: NSTrackingArea?

    init(
        frame: NSRect,
        displayID: UInt32,
        displayName: String,
        pixelWidth: Int,
        pixelHeight: Int,
        multiDisplay: Bool,
        hideShortcuts: Bool
    ) {
        self.displayID = displayID
        self.displayName = displayName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.multiDisplay = multiDisplay
        self.hideShortcuts = hideShortcuts
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?()
        NSCursor.pointingHand.set()
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?()
        NSCursor.pointingHand.set()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else if event.keyCode == 36 || event.keyCode == 76 {
            onSelect?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor(srgbRed: 0.30, green: 0.64, blue: 1.0, alpha: 1.0)
        if isHighlighted {
            // Subtle blue wash so the live desktop stays completely clear.
            accent.withAlphaComponent(0.07).setFill()
            bounds.fill()

            // Crisp vivid outer highlight frame around the pointed display.
            let borderWidth: CGFloat = 6
            let outerRect = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)
            accent.setStroke()
            let outerPath = NSBezierPath(roundedRect: outerRect, xRadius: 8, yRadius: 8)
            outerPath.lineWidth = borderWidth
            outerPath.stroke()

            // Thin luminous inner hairline for depth.
            NSColor.white.withAlphaComponent(0.45).setStroke()
            let innerPath = NSBezierPath(roundedRect: bounds.insetBy(dx: borderWidth + 1, dy: borderWidth + 1), xRadius: 6, yRadius: 6)
            innerPath.lineWidth = 1
            innerPath.stroke()

            // Floating dark pill banner near top center.
            let title = String(format: MacText.displayLabel, displayName, pixelWidth, pixelHeight)
            let subtitle: String
            if hideShortcuts {
                subtitle = MacText.displayHighlightHintNoKey
            } else if multiDisplay {
                subtitle = MacText.displayHighlightHint
            } else {
                subtitle = MacText.displayHighlightHintSingle
            }
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.94, green: 0.96, blue: 0.99, alpha: 1),
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0.64, green: 0.72, blue: 0.82, alpha: 1),
            ]
            let titleSize = (title as NSString).size(withAttributes: titleAttrs)
            let subSize = (subtitle as NSString).size(withAttributes: subAttrs)
            let pillW = max(titleSize.width, subSize.width) + 44
            let pillH = titleSize.height + subSize.height + 26
            let pillRect = NSRect(
                x: (bounds.width - pillW) / 2,
                y: 44,
                width: pillW,
                height: pillH
            )
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 13, yRadius: 13)
            NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 0.92).setFill()
            pillPath.fill()
            accent.withAlphaComponent(0.85).setStroke()
            pillPath.lineWidth = 1.5
            pillPath.stroke()

            (title as NSString).draw(
                at: NSPoint(x: pillRect.midX - titleSize.width / 2, y: pillRect.minY + 11),
                withAttributes: titleAttrs
            )
            (subtitle as NSString).draw(
                at: NSPoint(x: pillRect.midX - subSize.width / 2, y: pillRect.minY + 15 + titleSize.height),
                withAttributes: subAttrs
            )
        } else {
            // Soft dim scrim on non-pointed displays for clear focus contrast.
            NSColor.black.withAlphaComponent(0.32).setFill()
            bounds.fill()
        }
    }
}

@MainActor final class DisplayHighlightPicker {
    struct Entry {
        let id: UInt32
        let name: String
        let pixelWidth: Int
        let pixelHeight: Int
        let frame: CGRect
        let screen: NSScreen?
    }

    private var entries: [Entry]
    private var windows: [DisplayOverlayPanel] = []
    private var activeID: UInt32?
    private var completed = false
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var timer: Timer?
    private let completion: (UInt32?) -> Void

    static func displayID(at mouseLocation: NSPoint, in entries: [Entry]) -> UInt32? {
        entries.first(where: { $0.frame.contains(mouseLocation) })?.id ?? entries.first?.id
    }

    init(entries: [Entry], hideShortcuts: Bool, completion: @escaping (UInt32?) -> Void) {
        self.entries = entries
        self.completion = completion
        let multi = entries.count > 1

        for entry in entries {
            let panel: DisplayOverlayPanel
            if let screen = entry.screen {
                panel = DisplayOverlayPanel(
                    contentRect: NSRect(origin: .zero, size: entry.frame.size),
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false,
                    screen: screen
                )
            } else {
                panel = DisplayOverlayPanel(
                    contentRect: entry.frame,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
            }
            panel.setFrame(entry.frame, display: false)
            panel.acceptsMouseMovedEvents = true
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary]
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = false
            panel.level = .floating

            let view = DisplayHighlightView(
                frame: NSRect(origin: .zero, size: entry.frame.size),
                displayID: entry.id,
                displayName: entry.name,
                pixelWidth: entry.pixelWidth,
                pixelHeight: entry.pixelHeight,
                multiDisplay: multi,
                hideShortcuts: hideShortcuts
            )
            view.onHover = { [weak self] in
                self?.setActive(entry.id)
            }
            view.onSelect = { [weak self] in
                self?.finish(entry.id)
            }
            view.onCancel = { [weak self] in
                self?.finish(nil)
            }
            panel.contentView = view
            windows.append(panel)
        }
    }

    func present() {
        guard !completed else { return }
        NSApp.activate(ignoringOtherApps: true)
        windows.forEach { $0.orderFrontRegardless() }
        syncFromPointer()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.completed else { return event }
            if event.keyCode == 53 {
                self.finish(nil)
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76, let id = self.activeID {
                self.finish(id)
                return nil
            }
            return event
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncFromPointer() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.035, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncFromPointer() }
        }
    }

    private func syncFromPointer() {
        guard !completed else { return }
        if let id = Self.displayID(at: NSEvent.mouseLocation, in: entries) {
            setActive(id)
        }
    }

    private func setActive(_ id: UInt32) {
        guard activeID != id else { return }
        activeID = id
        for panel in windows {
            if let view = panel.contentView as? DisplayHighlightView {
                let hit = view.displayID == id
                view.isHighlighted = hit
                if hit {
                    panel.makeKey()
                    panel.makeFirstResponder(view)
                }
            }
        }
        NSCursor.pointingHand.set()
    }

    private func finish(_ selectedID: UInt32?) {
        guard !completed else { return }
        completed = true
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor); self.mouseMonitor = nil }
        for panel in windows {
            if let view = panel.contentView as? DisplayHighlightView {
                view.onHover = nil
                view.onSelect = nil
                view.onCancel = nil
            }
            panel.orderOut(nil)
            panel.close()
        }
        windows.removeAll()
        NSCursor.arrow.set()
        completion(selectedID)
    }
}

// MARK: - Google Meet-Style Window Thumbnail Picker

struct WindowPickerItem {
    let id: UInt32
    let appName: String
    let title: String
    let width: Int
    let height: Int
    let appIcon: NSImage?
    let window: SCWindow?

    var searchableText: String { "\(appName) \(title)".lowercased() }

    static func filter(_ items: [WindowPickerItem], query: String) -> [WindowPickerItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { $0.searchableText.contains(q) }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class WindowCardView: NSView {
    let item: WindowPickerItem
    var onSelect: (() -> Void)?
    var onConfirm: (() -> Void)?
    var isSelected = false {
        didSet {
            if oldValue != isSelected { needsDisplay = true }
        }
    }
    private var isHovered = false {
        didSet {
            if oldValue != isHovered { needsDisplay = true }
        }
    }
    private let thumbStage = NSView()
    private let thumbView = NSImageView()
    private let fallbackIconView = NSImageView()
    private var tracking: NSTrackingArea?

    init(frame: NSRect, item: WindowPickerItem, thumbnail: NSImage?) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true

        thumbStage.wantsLayer = true
        thumbStage.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.067, blue: 0.086, alpha: 1).cgColor
        thumbStage.layer?.cornerRadius = 8
        thumbStage.layer?.masksToBounds = true
        thumbStage.frame = NSRect(x: 10, y: 10, width: frame.width - 20, height: 132)
        addSubview(thumbStage)

        thumbView.frame = thumbStage.bounds.insetBy(dx: 4, dy: 4)
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.imageAlignment = .alignCenter
        thumbStage.addSubview(thumbView)

        fallbackIconView.frame = NSRect(
            x: (thumbStage.bounds.width - 44) / 2,
            y: (thumbStage.bounds.height - 44) / 2,
            width: 44,
            height: 44
        )
        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown
        fallbackIconView.image = item.appIcon
        fallbackIconView.alphaValue = 0.65
        thumbStage.addSubview(fallbackIconView)

        let iconView = NSImageView(frame: NSRect(x: 10, y: 150, width: 18, height: 18))
        iconView.image = item.appIcon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        let dimLabel = NSTextField(labelWithString: "\(item.width) × \(item.height)")
        dimLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        dimLabel.textColor = NSColor(srgbRed: 0.56, green: 0.63, blue: 0.72, alpha: 1)
        dimLabel.alignment = .right
        dimLabel.sizeToFit()
        let dimW = min(dimLabel.frame.width + 4, 86)
        dimLabel.frame = NSRect(x: frame.width - 10 - dimW, y: 151, width: dimW, height: 16)
        addSubview(dimLabel)

        let appLabel = NSTextField(labelWithString: item.appName)
        appLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        appLabel.textColor = NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1)
        appLabel.lineBreakMode = .byTruncatingTail
        appLabel.frame = NSRect(x: 34, y: 150, width: max(40, frame.width - 48 - dimW), height: 18)
        addSubview(appLabel)

        let titleLabel = NSTextField(labelWithString: item.title)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        titleLabel.textColor = NSColor(srgbRed: 0.60, green: 0.66, blue: 0.75, alpha: 1)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.frame = NSRect(x: 10, y: 173, width: frame.width - 20, height: 16)
        addSubview(titleLabel)

        setThumbnail(thumbnail)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func setThumbnail(_ image: NSImage?) {
        if let image {
            thumbView.image = image
            thumbView.isHidden = false
            fallbackIconView.isHidden = true
        } else {
            thumbView.image = nil
            thumbView.isHidden = true
            fallbackIconView.isHidden = false
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
        if event.clickCount >= 2 {
            onConfirm?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
        if isSelected {
            NSColor(srgbRed: 0.11, green: 0.20, blue: 0.31, alpha: 1).setFill()
            path.fill()
            NSColor(srgbRed: 0.30, green: 0.64, blue: 1.0, alpha: 1).setStroke()
            path.lineWidth = 2
            path.stroke()
        } else if isHovered {
            NSColor(srgbRed: 0.16, green: 0.20, blue: 0.25, alpha: 1).setFill()
            path.fill()
            NSColor(srgbRed: 0.32, green: 0.38, blue: 0.47, alpha: 1).setStroke()
            path.lineWidth = 1.2
            path.stroke()
        } else {
            NSColor(srgbRed: 0.13, green: 0.15, blue: 0.19, alpha: 1).setFill()
            path.fill()
            NSColor(srgbRed: 0.19, green: 0.22, blue: 0.28, alpha: 1).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

@MainActor final class WindowThumbnailPicker: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    private let allItems: [WindowPickerItem]
    private var filteredItems: [WindowPickerItem]
    private var thumbnails: [UInt32: NSImage] = [:]
    private var cardsByID: [UInt32: WindowCardView] = [:]
    private var selectedID: UInt32?
    private var panel: NSPanel!
    private let countLabel = NSTextField(labelWithString: "")
    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let gridContainer = FlippedView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerSummary = NSTextField(labelWithString: "")
    private let captureButton = NSButton(title: "", target: nil, action: nil)
    private var thumbTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var completed = false
    private let completion: (UInt32?) -> Void

    init(windows: [SCWindow], completion: @escaping (UInt32?) -> Void) {
        self.allItems = windows.map { w in
            let app = w.owningApplication
            let appName = app?.applicationName ?? MacText.application
            let rawTitle = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? MacText.untitledWindow : rawTitle
            let icon = app.flatMap { NSRunningApplication(processIdentifier: $0.processID)?.icon }
            return WindowPickerItem(
                id: w.windowID,
                appName: appName,
                title: title,
                width: Int(w.frame.width.rounded()),
                height: Int(w.frame.height.rounded()),
                appIcon: icon,
                window: w
            )
        }
        self.filteredItems = self.allItems
        self.selectedID = self.allItems.first?.id
        self.completion = completion
        super.init()
        buildUI()
    }

    private func buildUI() {
        let size = NSSize(width: 880, height: 620)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let origin: NSPoint
        if let vf = screen?.visibleFrame {
            origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2)
        } else {
            origin = NSPoint(x: 160, y: 140)
        }

        panel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(srgbRed: 0.09, green: 0.11, blue: 0.14, alpha: 1)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.095, blue: 0.125, alpha: 1).cgColor
        panel.contentView = root

        // Header bar
        let headerH: CGFloat = 58
        let header = FlippedView(frame: NSRect(x: 0, y: 0, width: size.width, height: headerH))
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor(srgbRed: 0.13, green: 0.15, blue: 0.185, alpha: 1).cgColor
        root.addSubview(header)

        let titleField = NSTextField(labelWithString: MacText.chooseWindow)
        titleField.font = .systemFont(ofSize: 15, weight: .bold)
        titleField.textColor = NSColor(srgbRed: 0.94, green: 0.96, blue: 0.99, alpha: 1)
        titleField.sizeToFit()
        titleField.frame = NSRect(x: 72, y: 19, width: titleField.frame.width + 8, height: 22)
        header.addSubview(titleField)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        countLabel.textColor = NSColor(srgbRed: 0.56, green: 0.72, blue: 0.95, alpha: 1)
        countLabel.frame = NSRect(x: titleField.frame.maxX + 6, y: 21, width: 140, height: 18)
        header.addSubview(countLabel)

        searchField.placeholderString = MacText.windowSearchPlaceholder
        searchField.frame = NSRect(x: size.width - 266, y: 15, width: 248, height: 28)
        searchField.delegate = self
        header.addSubview(searchField)

        let topRule = NSView(frame: NSRect(x: 0, y: headerH - 1, width: size.width, height: 1))
        topRule.wantsLayer = true
        topRule.layer?.backgroundColor = NSColor(srgbRed: 0.19, green: 0.22, blue: 0.28, alpha: 1).cgColor
        header.addSubview(topRule)

        // Footer bar
        let footerH: CGFloat = 56
        let footer = FlippedView(frame: NSRect(x: 0, y: size.height - footerH, width: size.width, height: footerH))
        footer.wantsLayer = true
        footer.layer?.backgroundColor = NSColor(srgbRed: 0.13, green: 0.15, blue: 0.185, alpha: 1).cgColor
        root.addSubview(footer)

        let botRule = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: 1))
        botRule.wantsLayer = true
        botRule.layer?.backgroundColor = NSColor(srgbRed: 0.19, green: 0.22, blue: 0.28, alpha: 1).cgColor
        footer.addSubview(botRule)

        footerSummary.font = .systemFont(ofSize: 12, weight: .medium)
        footerSummary.textColor = NSColor(srgbRed: 0.62, green: 0.68, blue: 0.77, alpha: 1)
        footerSummary.lineBreakMode = .byTruncatingTail
        footerSummary.frame = NSRect(x: 18, y: 19, width: size.width - 240, height: 18)
        footer.addSubview(footerSummary)

        let cancelBtn = NSButton(title: MacText.cancel, target: self, action: #selector(cancelClicked))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.frame = NSRect(x: size.width - 204, y: 13, width: 82, height: 30)
        footer.addSubview(cancelBtn)

        captureButton.title = MacText.captureWindow
        captureButton.target = self
        captureButton.action = #selector(captureClicked)
        captureButton.bezelStyle = .rounded
        captureButton.keyEquivalent = "\r"
        captureButton.bezelColor = NSColor(srgbRed: 0.25, green: 0.56, blue: 0.96, alpha: 1)
        captureButton.frame = NSRect(x: size.width - 114, y: 13, width: 98, height: 30)
        footer.addSubview(captureButton)

        // Scrollable 3-column thumbnail grid
        scrollView.frame = NSRect(x: 0, y: headerH, width: size.width, height: size.height - headerH - footerH)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = gridContainer
        root.addSubview(scrollView)

        emptyLabel.stringValue = MacText.windowNoMatch
        emptyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptyLabel.textColor = NSColor(srgbRed: 0.55, green: 0.61, blue: 0.70, alpha: 1)
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 0, y: scrollView.frame.midY - 12, width: size.width, height: 24)
        emptyLabel.isHidden = true
        root.addSubview(emptyLabel)

        rebuildGrid()
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        startThumbnailCapture()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.completed, event.window === self.panel else { return event }
            if event.keyCode == 53 {
                self.finish(nil)
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if let id = self.selectedID {
                    self.finish(id)
                }
                return nil
            }
            // Arrow key navigation when search field isn't editing text.
            let editingSearch = self.panel.firstResponder is NSTextView
            if !editingSearch {
                switch event.keyCode {
                case 123: self.moveSelection(by: -1); return nil // Left
                case 124: self.moveSelection(by: 1); return nil  // Right
                case 125: self.moveSelection(by: 3); return nil  // Down
                case 126: self.moveSelection(by: -3); return nil // Up
                default: break
                }
            }
            return event
        }
    }

    private func startThumbnailCapture() {
        let items = allItems
        thumbTask = Task { [weak self] in
            // Fetch live thumbnails in bounded parallel batches for fast pop-in.
            await withTaskGroup(of: (UInt32, CGImage?).self) { group in
                var iterator = items.makeIterator()
                for _ in 0..<4 {
                    if let next = iterator.next() {
                        group.addTask { await Self.captureThumbnail(next) }
                    }
                }
                while let (id, cg) = await group.next() {
                    if Task.isCancelled { break }
                    if let cg {
                        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                        await MainActor.run { [weak self] in
                            guard let self, !self.completed else { return }
                            self.thumbnails[id] = image
                            self.cardsByID[id]?.setThumbnail(image)
                        }
                    }
                    if let next = iterator.next() {
                        group.addTask { await Self.captureThumbnail(next) }
                    }
                }
            }
        }
    }

    private nonisolated static func captureThumbnail(_ item: WindowPickerItem) async -> (UInt32, CGImage?) {
        guard let window = item.window else { return (item.id, nil) }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.scalesToFit = true
        let w = max(1.0, window.frame.width)
        let h = max(1.0, window.frame.height)
        let maxW = 460.0
        let maxH = 280.0
        let ratio = min(maxW / w, maxH / h, 1.0)
        config.width = max(48, Int((w * ratio).rounded()))
        config.height = max(36, Int((h * ratio).rounded()))
        config.colorSpaceName = CGColorSpace.sRGB
        let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (item.id, cg)
    }

    private func rebuildGrid() {
        gridContainer.subviews.forEach { $0.removeFromSuperview() }
        cardsByID.removeAll()

        let cols = 3
        let pad: CGFloat = 18
        let gap: CGFloat = 14
        let viewW = scrollView.contentSize.width
        let cardW = floor((viewW - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let cardH: CGFloat = 198

        for (index, item) in filteredItems.enumerated() {
            let row = index / cols
            let col = index % cols
            let frame = NSRect(
                x: pad + CGFloat(col) * (cardW + gap),
                y: pad + CGFloat(row) * (cardH + gap),
                width: cardW,
                height: cardH
            )
            let card = WindowCardView(frame: frame, item: item, thumbnail: thumbnails[item.id])
            card.isSelected = item.id == selectedID
            card.onSelect = { [weak self] in
                self?.select(item.id)
            }
            card.onConfirm = { [weak self] in
                self?.finish(item.id)
            }
            gridContainer.addSubview(card)
            cardsByID[item.id] = card
        }

        let rows = (filteredItems.count + cols - 1) / cols
        let contentH = max(scrollView.contentSize.height, pad * 2 + CGFloat(rows) * cardH + CGFloat(max(0, rows - 1)) * gap)
        gridContainer.frame = NSRect(x: 0, y: 0, width: viewW, height: contentH)
        emptyLabel.isHidden = !filteredItems.isEmpty
        countLabel.stringValue = String(format: MacText.windowCount, filteredItems.count)
        updateFooter()
    }

    private func select(_ id: UInt32) {
        selectedID = id
        for (cardID, card) in cardsByID {
            card.isSelected = cardID == id
        }
        updateFooter()
    }

    private func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }
        let currentIndex = filteredItems.firstIndex(where: { $0.id == selectedID }) ?? 0
        let nextIndex = max(0, min(filteredItems.count - 1, currentIndex + delta))
        let nextID = filteredItems[nextIndex].id
        select(nextID)
        if let card = cardsByID[nextID] {
            gridContainer.scrollToVisible(card.frame.insetBy(dx: 0, dy: -16))
        }
    }

    private func updateFooter() {
        if let id = selectedID, let item = filteredItems.first(where: { $0.id == id }) {
            footerSummary.stringValue = "\(item.appName) — \(item.title)  (\(item.width) × \(item.height))"
            captureButton.isEnabled = true
        } else {
            footerSummary.stringValue = MacText.windowPickerHint
            captureButton.isEnabled = false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        filteredItems = WindowPickerItem.filter(allItems, query: searchField.stringValue)
        if !filteredItems.contains(where: { $0.id == selectedID }) {
            selectedID = filteredItems.first?.id
        }
        rebuildGrid()
    }

    @objc private func captureClicked() {
        if let id = selectedID { finish(id) }
    }

    @objc private func cancelClicked() {
        finish(nil)
    }

    func windowWillClose(_ notification: Notification) {
        finish(nil)
    }

    private func finish(_ id: UInt32?) {
        guard !completed else { return }
        completed = true
        thumbTask?.cancel()
        thumbTask = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        panel.delegate = nil
        panel.orderOut(nil)
        panel.close()
        NSCursor.arrow.set()
        completion(id)
    }
}
