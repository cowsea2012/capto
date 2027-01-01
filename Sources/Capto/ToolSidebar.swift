import AppKit
import EditorCore
import MacPlatform


extension Tool {
    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .ellipse: return "oval"
        case .line: return "line.diagonal"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .stamp: return "checkmark.seal"
        case .pixelate: return "square.grid.3x3.fill"
        case .crop: return "crop"
        }
    }
    var instruction: String {
        switch self {
        case .select: return "點選物件後拖曳移動；\n拖動控制點可調整大小。"
        case .arrow: return "在畫布上拖曳，\n由起點指向要標註的位置。"
        case .text: return "直接在畫布輸入；⌘Return 完成。\n拖四角調框，文字自動適應。"
        case .rectangle, .roundedRectangle, .ellipse: return "在畫布上拖曳繪製形狀；\n可切換外框或填色。"
        case .line: return "拖曳起點到終點畫出直線。"
        case .pen: return "按住滑鼠自由繪畫；\n放開後完成一筆。"
        case .highlight: return "拖曳畫出半透明標記，\n保留底下文字的可讀性。"
        case .stamp: return "舊版圖章（僅相容顯示）"
        case .pixelate: return "框選需要模糊的底圖區域；\n強度越大，方塊越粗。"
        case .crop: return "拖四邊／角點調整，框內移動；\n右上套用／取消，Return／Esc。"
        }
    }
    var hasFill: Bool { [.rectangle, .roundedRectangle, .ellipse].contains(self) }
    var usesFontSize: Bool { self == .text || self == .stamp }
    var usesStroke: Bool { ![.select, .text, .stamp, .crop].contains(self) }
    var usesColor: Bool { ![.select, .pixelate, .crop].contains(self) }
}

/// Native toggle semantics with an explicit visual selected state, independent of macOS button tint.
@MainActor private final class ToolTile: NSButton {
    let tool: Tool
    var shortcut = "" { didSet { updateDescription() } }
    private var hovering = false
    private var hoverArea: NSTrackingArea?
    var active = false {
        didSet {
            state = active ? .on : .off
            setAccessibilityValue(active ? "已選取" : "未選取")
            needsDisplay = true
        }
    }
    init(tool: Tool, target: AnyObject, action: Selector) {
        self.tool = tool
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = tool.title
        identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
        isBordered = false
        setButtonType(.toggle)
        focusRingType = .exterior
        font = .systemFont(ofSize: 11, weight: .medium)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 50).isActive = true
        updateDescription()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    private func updateDescription() {
        let name = tool.title
        toolTip = name + (shortcut.isEmpty ? "" : "（\(shortcut)）") + "\n" + tool.instruction
        setAccessibilityLabel(name)
        setAccessibilityHelp(tool.instruction)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        (active ? EditorTheme.selection : hovering ? EditorTheme.hover : EditorTheme.control).setFill()
        path.fill()
        if active {
            EditorTheme.accent.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        if isHighlighted { NSColor.white.withAlphaComponent(0.07).setFill(); path.fill() }
        let foreground = active ? EditorTheme.accent : NSColor(calibratedWhite: 0.87, alpha: 1)
        let symbol = tool.symbolName
        let config = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium).applying(.init(paletteColors: [foreground]))
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.draw(in: NSRect(x: (bounds.width - 21) / 2, y: 8, width: 21, height: 21), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let text = tool.title as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: active ? .semibold : .medium), .foregroundColor: active ? NSColor.white : foreground]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: 32), withAttributes: attrs)
        if active {
            let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .bold).applying(.init(paletteColors: [EditorTheme.accent])))
            check?.draw(in: NSRect(x: bounds.width - 17, y: 7, width: 10, height: 10), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
}

private final class FlippedSidebarContent: NSView { override var isFlipped: Bool { true } }

/// Continuous value feedback, with one style commit per mouse gesture.
@MainActor private final class LiveValueSlider: NSSlider {
    private(set) var isTrackingMouse = false
    override func mouseDown(with event: NSEvent) {
        isTrackingMouse = true
        super.mouseDown(with: event)
        isTrackingMouse = false
        if let action { sendAction(action, to: target) }
    }
}

@MainActor final class ToolSidebar: NSView {
    static let panelWidth: CGFloat = 204
    var onToolSelected: ((Tool) -> Void)?
    var onStyleChanged: ((Style) -> Void)?
    var onColorChosen: ((Style) -> Void)?

    private let scrollView = NSScrollView()
    private let content = FlippedSidebarContent()
    private let stack = NSStackView()
    private var tiles: [Tool: ToolTile] = [:]
    private var shownStyle = Style()
    private var activeTool: Tool = .arrow
    private var inspectedTool: Tool = .arrow
    private let contextLabel = NSTextField(labelWithString: "目前工具")
    private let nameLabel = NSTextField(labelWithString: "箭頭")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let colorWell = NSColorWell()
    private let colorValue = NSTextField(labelWithString: "")
    private let recentPalette = NSStackView()
    private let recentRows = [NSStackView(), NSStackView()]
    private var swatches: [RecentColorSwatch] = []
    private let sizeTitle = NSTextField(labelWithString: "線寬")
    private let sizeValue = NSTextField(labelWithString: "6 px")
    private let sizeSlider = LiveValueSlider(value: 6, minValue: 1, maxValue: 64, target: nil, action: nil)
    private let fillControl = NSSegmentedControl(labels: ["外框", "填色"], trackingMode: .selectOne, target: nil, action: nil)
    private let colorGroup = NSStackView()
    private let sizeGroup = NSStackView()
    private let fillGroup = NSStackView()
    private let noSettingsLabel = NSTextField(wrappingLabelWithString: "點選畫布上的物件後，\n這裡會顯示它的設定。")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = EditorTheme.panel.cgColor
        build()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func text(_ value: String) -> NSTextField {
        let label = NSTextField(labelWithString: value)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        return label
    }
    private func add(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func configureGroup(_ group: NSStackView, views: [NSView]) {
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 7
        group.detachesHiddenViews = true
        for view in views {
            group.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        }
        add(group)
    }
    private func headingRow(_ leading: NSView, _ trailing: NSView) -> NSView {
        let view = NSView()
        for child in [leading, trailing] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
            child.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([view.heightAnchor.constraint(equalToConstant: 19), leading.leadingAnchor.constraint(equalTo: view.leadingAnchor), trailing.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        return view
    }
    private func build() {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = content
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([scrollView.leadingAnchor.constraint(equalTo: leadingAnchor), scrollView.trailingAnchor.constraint(equalTo: trailingAnchor), scrollView.topAnchor.constraint(equalTo: topAnchor), scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14), stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), stack.widthAnchor.constraint(equalToConstant: Self.panelWidth - 24)])
        add(text("標註工具"))
        let grid = NSStackView()
        grid.orientation = .vertical
        grid.spacing = 6
        let tools: [[Tool]] = [[.select, .arrow], [.text, .line], [.rectangle, .roundedRectangle], [.ellipse, .pen], [.highlight, .pixelate], [.crop]]
        for pair in tools {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 6
            row.distribution = .fillEqually
            for tool in pair {
                let tile = ToolTile(tool: tool, target: self, action: #selector(toolClicked(_:)))
                tiles[tool] = tile
                row.addArrangedSubview(tile)
            }
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        add(grid)
        let divider = NSBox(); divider.boxType = .separator; add(divider)
        contextLabel.font = .systemFont(ofSize: 10, weight: .medium)
        contextLabel.textColor = .secondaryLabelColor
        add(contextLabel)
        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.textColor = .white
        shortcutLabel.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        shortcutLabel.textColor = .secondaryLabelColor
        add(headingRow(nameLabel, shortcutLabel))
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = EditorTheme.muted
        hintLabel.maximumNumberOfLines = 3
        add(hintLabel)
        colorWell.color = Color.pink.nsColor
        colorWell.colorWellStyle = .minimal
        colorWell.isContinuous = false
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 38).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let colorRow = NSStackView(views: [colorWell, colorValue])
        colorRow.spacing = 10
        colorValue.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        colorValue.textColor = .labelColor
        recentPalette.orientation = .vertical
        recentPalette.alignment = .leading
        recentPalette.spacing = 4
        recentPalette.detachesHiddenViews = true
        recentPalette.addArrangedSubview(text("最近使用"))
        for row in recentRows {
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 4
            recentPalette.addArrangedSubview(row)
        }
        configureGroup(colorGroup, views: [text("顏色"), colorRow, recentPalette])
        sizeTitle.font = .systemFont(ofSize: 11, weight: .medium)
        sizeTitle.textColor = .secondaryLabelColor
        sizeValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeChanged)
        configureGroup(sizeGroup, views: [headingRow(sizeTitle, sizeValue), sizeSlider])
        fillControl.target = self
        fillControl.action = #selector(fillChanged)
        fillControl.setAccessibilityLabel("形狀樣式")
        configureGroup(fillGroup, views: [text("形狀樣式"), fillControl])
        noSettingsLabel.font = .systemFont(ofSize: 11)
        noSettingsLabel.textColor = .secondaryLabelColor
        add(noSettingsLabel)
        update(tool: .arrow, selected: nil, style: Style(), shortcuts: [:])
    }
    override func layout() {
        super.layout()
        content.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, stack.fittingSize.height + 28)))
    }
    func update(tool: Tool, selected: Annotation?, style: Style, shortcuts: [Tool: String], recentColors: [Color] = []) {
        activeTool = tool
        inspectedTool = selected?.tool ?? tool
        shownStyle = selected?.style ?? style
        for (kind, tile) in tiles {
            tile.active = kind == tool
            tile.shortcut = shortcuts[kind] ?? ""
        }
        contextLabel.stringValue = selected == nil ? "目前工具" : "目前工具 · \(tool.title)  /  物件設定"
        nameLabel.stringValue = selected.map { "已選取\($0.tool.title)" } ?? tool.title
        nameLabel.setAccessibilityLabel(nameLabel.stringValue)
        shortcutLabel.stringValue = selected == nil ? shortcuts[tool] ?? "" : ""
        hintLabel.stringValue = selected == nil ? tool.instruction : "拖物件移動，拖控制點調整。\n點文字可直接編輯內容。"
        colorGroup.isHidden = inspectedTool == .stamp || !inspectedTool.usesColor
        sizeGroup.isHidden = inspectedTool == .stamp || !(inspectedTool.usesFontSize || inspectedTool.usesStroke)
        fillGroup.isHidden = !inspectedTool.hasFill
        noSettingsLabel.isHidden = inspectedTool != .select
        colorWell.color = shownStyle.color.nsColor
        colorValue.stringValue = shownStyle.color.swatchHex
        colorWell.setAccessibilityLabel("\(inspectedTool.title)顏色")
        updateRecentPalette(recentColors)
        sizeTitle.stringValue = inspectedTool == .pixelate ? "像素化強度" : inspectedTool == .text ? "字級" : inspectedTool == .highlight ? "筆刷粗細" : "線寬"
        let size = inspectedTool.usesFontSize ? shownStyle.fontSize : shownStyle.width
        sizeSlider.minValue = (inspectedTool.usesFontSize ? min(8,size) : 1) * sizeScale
        sizeSlider.maxValue = max(inspectedTool.usesFontSize ? 144 : 64, size) * sizeScale
        sizeSlider.doubleValue = size * sizeScale
        sizeSlider.setAccessibilityLabel(sizeTitle.stringValue)
        updateSizeValue()
        fillControl.selectedSegment = shownStyle.filled ? 1 : 0
        needsLayout = true
    }
    private func updateRecentPalette(_ colors: [Color]) {
        recentPalette.isHidden = colors.isEmpty
        if swatches.map(\.color) != colors {
            let focused = window?.firstResponder as? RecentColorSwatch
            let existing = Dictionary(uniqueKeysWithValues: swatches.map { ($0.color.swatchID, $0) })
            for row in recentRows {
                for view in row.arrangedSubviews {
                    row.removeArrangedSubview(view)
                    view.removeFromSuperview()
                }
            }
            swatches = colors.map { color in
                if let previous = existing[color.swatchID], previous.color == color { return previous }
                return RecentColorSwatch(color: color, target: self, action: #selector(recentColorClicked(_:)))
            }
            for (index, swatch) in swatches.enumerated() {
                recentRows[index / 5].addArrangedSubview(swatch)
            }
            for row in recentRows { row.isHidden = row.arrangedSubviews.isEmpty }
            if let focused, swatches.contains(focused) { window?.makeFirstResponder(focused) }
        }
        for swatch in swatches { swatch.active = swatch.color.swatchID == shownStyle.color.swatchID }
    }
    private var sizeScale: Double { inspectedTool == .highlight ? 4 : 1 }
    private func updateSizeValue() {
        let size = inspectedTool.usesFontSize ? shownStyle.fontSize : shownStyle.width
        let value = Int((size * sizeScale).rounded())
        sizeValue.stringValue = inspectedTool == .pixelate ? "\(value) 級" : "\(value) px"
        sizeSlider.toolTip = sizeTitle.stringValue + " · " + sizeValue.stringValue
    }
    @objc private func toolClicked(_ sender: ToolTile) {
        // NSButton toggles itself before sending the action; clicking the current tool must not turn it off.
        onToolSelected?(sender.tool)
    }
    @objc private func colorChanged() { chooseColor(Color(colorWell.color)) }
    @objc private func recentColorClicked(_ sender: RecentColorSwatch) {
        chooseColor(sender.color)
        if sender.active { sender.animateSelection() }
    }
    private func chooseColor(_ color: Color) {
        var chosenStyle = shownStyle
        chosenStyle.color = color
        onColorChosen?(chosenStyle)
    }
    @objc private func sizeChanged() {
        if inspectedTool.usesFontSize { shownStyle.fontSize = max(0.1,(sizeSlider.doubleValue / sizeScale).rounded()) }
        else { shownStyle.width = (sizeSlider.doubleValue / sizeScale).rounded() }
        updateSizeValue()
        // Keep the label live without re-rendering the image, saving preferences,
        // or adding an undo entry for every intermediate mouse position.
        if !sizeSlider.isTrackingMouse { onStyleChanged?(shownStyle) }
    }
    @objc private func fillChanged() { shownStyle.filled = fillControl.selectedSegment == 1; onStyleChanged?(shownStyle) }
}
