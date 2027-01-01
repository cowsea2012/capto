import AppKit
import Carbon
import EditorCore
import MacPlatform
import PlatformContracts

extension Tool {
    var interfaceTitle: String {
        let titles: [Tool:String] = [.select:"Select", .arrow:"Arrow", .text:"Text", .rectangle:"Rectangle",
            .roundedRectangle:"Rounded rect", .ellipse:"Ellipse", .line:"Line", .pen:"Pen", .highlight:"Highlighter",
            .stamp:"Stamp", .pixelate:"Pixelate", .crop:"Crop"]
        return MacText.choose(titles[self] ?? rawValue, title)
    }
}

@MainActor final class SettingsWindowController: NSWindowController {
    enum Section: String, CaseIterable {
        case general = "一般", capture = "擷取", recording = "錄影", tools = "工具", updates = "更新"
        var label: String { MacText.choose(String(describing:self).capitalized, rawValue) }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .capture: return "viewfinder"
            case .recording: return "record.circle"
            case .tools: return "keyboard"
            case .updates: return "arrow.down.circle"
            }
        }
    }
    struct Actions {
        var loginEnabled: () -> Bool
        var setLogin: (Bool) throws -> Void
        var captureChoice: () -> HotkeyChoice?
        var setCapture: (HotkeyChoice?) throws -> Void
        var toolKeys: () -> [Tool: HotkeyChoice]
        var setToolKeys: ([Tool: HotkeyChoice]) throws -> Void
        var stopChoice: () -> HotkeyChoice?
        var setStop: (HotkeyChoice?) throws -> Void
        var captureStatus: () -> String = { "" }
        var openPermissions: () -> Void
        var checkUpdates: () -> Void
        var continueUpdate: () -> Void
    }
    private let tabs = NSTabViewController()
    private let destination: RecordingDestination
    private let actions: Actions
    private var monitor: Any?
    private let recorder = ShortcutRecorder(frame: .zero)
    private let disabled = NSButton(checkboxWithTitle: MacText.choose("Disable global shortcut", "停用全域快捷鍵"), target: nil, action: nil)
    private let folder = NSTextField(wrappingLabelWithString: "")
    private let login = NSButton(checkboxWithTitle: MacText.choose("Launch Capto at login", "登入時啟動 Capto"), target: nil, action: nil)
    private var toolFields: [Tool: ShortcutRecorder] = [:]
    private var currentTools: [Tool: NSTextField] = [:]
    private let captureCurrent = NSTextField(labelWithString: "")
    private let stopCurrent = NSTextField(labelWithString: "")
    private let stopRecorder = ShortcutRecorder(frame: .zero)
    private let stopDisabled = NSButton(checkboxWithTitle: MacText.choose("Disable stop shortcut", "停用停止錄影快捷鍵"), target: nil, action: nil)

    private let sections: [Section]
    init(destination: RecordingDestination, actions: Actions, sections: [Section] = Section.allCases) {
        self.sections = sections
        self.destination = destination; self.actions = actions
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 570), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = MacText.choose("Capto Settings", "Capto 設定"); window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 660, height: 570)
        super.init(window: window)
        tabs.tabStyle = .toolbar
        let panes: [(Section, SettingsPane)] = [
            (.general, generalPane()), (.capture, capturePane()), (.recording, recordingPane()),
            (.tools, toolsPane()), (.updates, updatesPane())
        ]
        for (section, pane) in panes where sections.contains(section) {
            let item = NSTabViewItem(viewController: pane)
            item.label = section.label; item.identifier = section.rawValue
            item.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: section.label)
            tabs.addTabViewItem(item)
        }
        window.contentViewController = tabs
        window.center()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true,
                  let recorder = self.window?.firstResponder as? ShortcutRecorder,
                  recorder.isArmed else { return event }
            return recorder.consume(event) ? nil : event
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    func present(_ section: Section = .general) {
        // Preserve un-applied edits if the user invokes the shortcut again.
        if window?.isVisible != true { refresh() }
        tabs.selectedTabViewItemIndex = sections.firstIndex(of: section) ?? 0
        showWindow(nil); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func consumeRegisteredShortcut(_ choice: HotkeyChoice) -> Bool {
        guard window?.isKeyWindow == true, let field = window?.firstResponder as? ShortcutRecorder, field.isArmed else { return false }
        field.record(choice); return true
    }
    var isRecordingShortcut: Bool { recorder.isArmed || stopRecorder.isArmed || toolFields.values.contains(where: { $0.isArmed }) }
    private func refresh() {
        login.state = actions.loginEnabled() ? .on : .off
        recorder.setSaved(actions.captureChoice())
        captureCurrent.stringValue = MacText.choose("Current: ", "目前：") + (actions.captureChoice()?.display ?? MacText.choose("Not set", "未設定")) + actions.captureStatus()
        stopRecorder.setSaved(actions.stopChoice()); stopDisabled.state = actions.stopChoice() == nil ? .on : .off
        stopCurrent.stringValue = MacText.choose("Current: ", "目前：") + (actions.stopChoice()?.display ?? MacText.choose("Not set", "未設定"))
        disabled.state = recorder.choice == nil ? .on : .off
        for (tool, field) in toolFields { field.setSaved(actions.toolKeys()[tool]); currentTools[tool]?.stringValue = MacText.choose("Current: ", "目前：") + (actions.toolKeys()[tool]?.display ?? MacText.choose("Not set", "未設定")) }
        refreshFolder()
    }
    private func run(_ body: () throws -> Void) {
        do { try body() }
        catch { let alert = NSAlert(error: error); if let window { alert.beginSheetModal(for: window) } }
    }
    private func generalPane() -> SettingsPane {
        login.target = self; login.action = #selector(changeLogin)
        return SettingsPane(title: MacText.choose("General", "一般"), subtitle: MacText.choose("Manage startup and local preferences.", "設定 Capto 的啟動與本機使用方式。"), groups: [
            SettingsGroup(title: MacText.choose("Startup", "啟動"), views: [login, SettingsPane.note(MacText.choose("Capto stays in the menu bar when you close the editor.", "關閉編輯器視窗後，Capto 仍會留在選單列。"))]),
            SettingsGroup(title: MacText.choose("Permissions", "權限"), views: [SettingsPane.note(MacText.choose("Screen recording permission is required for capture and recording.", "截圖及錄影需要 macOS 螢幕錄製權限。")), SettingsActionButton(MacText.choose("Open Screen Recording Settings", "開啟螢幕錄製權限設定"), action: actions.openPermissions)])
        ])
    }
    @objc private func changeLogin() {
        run { try actions.setLogin(login.state == .on) }
        login.state = actions.loginEnabled() ? .on : .off
    }
    private func capturePane() -> SettingsPane {
        recorder.onRecorded = { [weak self] in self?.disabled.state = .off }
        recorder.globalCapture = true
        recorder.bezelStyle = .rounded
        recorder.widthAnchor.constraint(equalToConstant: 350).isActive = true
        return SettingsPane(title: "擷取", subtitle: "從任何 App 使用十字框選速拍。", groups: [
            SettingsGroup(title: "全域快捷鍵", views: [
                SettingsPane.note("點選錄製，再按至少兩個修飾鍵與一個英文字母；Esc 取消，Tab 離開。系統拒絕時保留原快捷鍵。"), captureCurrent, recorder, disabled,
                SettingsActionButton(MacText.choose("Apply Shortcut", "套用快捷鍵")) { [weak self] in self?.applyCapture() },
                SettingsPane.note("其他 App 僅在自身視窗使用的快捷鍵無法完整偵測。")
            ])
        ])
    }
    private func applyCapture() {
        run {
            guard disabled.state == .on || (recorder.choice != nil && !recorder.invalidAttempt) else {
                throw ServiceError.unavailable("請錄製有效快捷鍵，或勾選停用。原設定已保留。")
            }
            try actions.setCapture(disabled.state == .on ? nil : recorder.choice)
            recorder.setSaved(actions.captureChoice())
            captureCurrent.stringValue = MacText.choose("Current: ", "目前：") + (actions.captureChoice()?.display ?? MacText.choose("Not set", "未設定")) + actions.captureStatus()
            disabled.state = recorder.choice == nil ? .on : .off
        }
    }
    private func recordingPane() -> SettingsPane {
        stopRecorder.onRecorded = { [weak self] in self?.stopDisabled.state = .off }
        folder.isSelectable = true; folder.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        return SettingsPane(title: "錄影", subtitle: "管理影片保存位置與錄影操作。", groups: [
            SettingsGroup(title: "影片保存資料夾", views: [folder,
                SettingsPane.row([
                    SettingsActionButton(MacText.choose("Choose Folder…", "選擇資料夾…")) { [weak self] in self?.chooseFolder() },
                    SettingsActionButton(MacText.choose("Reset to Downloads", "恢復下載資料夾")) { [weak self] in self?.destination.reset(); self?.refreshFolder() }
                ]), SettingsPane.note("選擇後立即保存，從下一次錄影生效。資料夾無法寫入時會提示重新選擇，不會改存到別處。")]),
            SettingsGroup(title: "聲音與停止", views: [SettingsPane.note("系統聲音可在主畫面的「區域錄影」旁開關；每次開啟 App 預設靜音。停止快捷鍵只在錄影期間使用。"), stopCurrent, stopRecorder, stopDisabled,
                SettingsActionButton(MacText.choose("Apply Stop Shortcut", "套用停止錄影快捷鍵")) { [weak self] in
                    guard let self else { return }
                    self.run {
                        guard self.stopDisabled.state == .on || (self.stopRecorder.choice != nil && !self.stopRecorder.invalidAttempt) else { throw ServiceError.unavailable("請錄製有效快捷鍵，或勾選停用。") }
                        try self.actions.setStop(self.stopDisabled.state == .on ? nil : self.stopRecorder.choice)
                        self.stopRecorder.setSaved(self.actions.stopChoice())
                        self.stopDisabled.state = self.actions.stopChoice() == nil ? .on : .off
                        self.stopCurrent.stringValue = MacText.choose("Current: ", "目前：") + (self.actions.stopChoice()?.display ?? MacText.choose("Not set", "未設定"))
                    }
                }])
        ])
    }
    private func refreshFolder() {
        folder.stringValue = destination.customDirectory?.path ?? (FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "下載資料夾")
    }
    private func chooseFolder() {
        guard let window else { return }
        let panel = NSOpenPanel(); panel.title = "選擇影片保存資料夾"
        panel.prompt = MacText.choose("Choose", "選擇"); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        panel.directoryURL = try? destination.directory()
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            self.run { try self.destination.select(url); self.refreshFolder() }
        }
    }
    private func toolsPane() -> SettingsPane {
        let rows = Tool.available.map { tool -> NSView in
            let label = NSTextField(labelWithString: tool.interfaceTitle)
            label.widthAnchor.constraint(equalToConstant: 100).isActive = true
            let current = NSTextField(labelWithString: MacText.choose("Current: ", "目前：") + (actions.toolKeys()[tool]?.display ?? MacText.choose("Not set", "未設定")))
            current.widthAnchor.constraint(equalToConstant: 130).isActive = true; currentTools[tool] = current
            let field = ShortcutRecorder(frame: .zero); field.setSaved(actions.toolKeys()[tool])
            field.widthAnchor.constraint(equalToConstant: 190).isActive = true
            field.setAccessibilityLabel(MacText.choose("\(tool.interfaceTitle) shortcut", "\(tool.interfaceTitle)快捷鍵")); toolFields[tool] = field
            return SettingsPane.row([label, current, field, SettingsActionButton(MacText.choose("Clear", "清除")) { field.setSaved(nil) }])
        }
        return SettingsPane(title: MacText.choose("Tools", "工具"), subtitle: MacText.choose("Click a field and press a shortcut. Esc cancels and Tab moves to the next field.", "點選工具可自訂快捷鍵。點選錄製完整組合，或清除個別設定；Esc 取消，Tab 離開。"), groups: [
            SettingsGroup(title: MacText.choose("Tool shortcuts", "工具快捷鍵"), views: rows + [SettingsActionButton(MacText.choose("Apply Tool Shortcuts", "套用工具快捷鍵")) { [weak self] in
                guard let self else { return }; self.window?.makeFirstResponder(nil)
                self.run {
                    guard !self.toolFields.values.contains(where: { $0.invalidAttempt }) else { throw ServiceError.unavailable(MacText.choose("Correct invalid shortcuts. Previous settings have been kept.", "請修正無效的快捷鍵。原設定已保留。")) }
                    try self.actions.setToolKeys(self.toolFields.compactMapValues { $0.choice })
                    for (tool, field) in self.toolFields {
                        field.setSaved(self.actions.toolKeys()[tool]); self.currentTools[tool]?.stringValue = MacText.choose("Current: ", "目前：") + (self.actions.toolKeys()[tool]?.display ?? MacText.choose("Not set", "未設定"))
                    }
                }
            }])
        ])
    }
    private func updatesPane() -> SettingsPane {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? MacText.choose("Local build", "本機開發版")
        return SettingsPane(title: MacText.choose("Updates", "更新"), subtitle: MacText.choose("Current version: \(version)", "目前版本：\(version)"), groups: [
            SettingsGroup(title: MacText.choose("Capto updates", "Capto 更新"), views: [SettingsPane.note(MacText.choose("Check for a new version or resume an update.", "檢查可用版本，或繼續先前延後的更新安裝。")),
                SettingsActionButton(MacText.choose("Check for Updates…", "檢查更新…"), action: actions.checkUpdates),
                SettingsActionButton(MacText.choose("Resume Update", "繼續安裝更新"), action: actions.continueUpdate)])
        ])
    }
}

/// Each section is a separate view controller; groups own their layout and can grow independently.
@MainActor private final class SettingsPane: NSViewController {
    init(title: String, subtitle: String, groups: [SettingsGroup]) {
        super.init(nibName: nil, bundle: nil)
        let content = NSStackView(); content.orientation = .vertical; content.alignment = .leading; content.spacing = 18
        let heading = NSTextField(labelWithString: title); heading.font = .systemFont(ofSize: 24, weight: .semibold)
        content.addArrangedSubview(heading); content.addArrangedSubview(Self.note(subtitle))
        for group in groups { content.addArrangedSubview(group) }
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let document = SettingsDocumentView(); scroll.documentView = document
        content.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(content)
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        for child in content.arrangedSubviews { child.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        view = scroll
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text); label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 13); return label
    }
    static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views); stack.spacing = 8; stack.alignment = .centerY; return stack
    }
}
@MainActor final class SettingsGroup: NSView {
    init(title: String, views: [NSView]) {
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = 8; layer?.borderWidth = 1
        let heading = NSTextField(labelWithString: title); heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let stack = NSStackView(views: [heading] + views)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false; addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
        for label in views.compactMap({ $0 as? NSTextField }) { label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.borderColor = NSColor.separatorColor.cgColor }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
@MainActor private final class SettingsActionButton: NSButton {
    private let handler: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        handler = action; super.init(frame: .zero); self.title = title; bezelStyle = .rounded
        target = self; self.action = #selector(invoke)
    }
    @objc private func invoke() { handler() }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor final class ShortcutRecorder: NSButton {
    var choice: HotkeyChoice? { didSet { if !isArmed { title = choice?.display ?? MacText.choose("Click to record", "未設定（點此錄製）") } } }
    var invalidAttempt = false
    var globalCapture = false
    var onRecorded: () -> Void = {}
    private(set) var isArmed = false
    private var previousChoice: HotkeyChoice?
    override init(frame: NSRect) {
        super.init(frame: frame); bezelStyle = .rounded; title = MacText.choose("Click to record", "未設定（點此錄製）")
        target = self; action = #selector(beginRecording)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    func setSaved(_ value: HotkeyChoice?) { isArmed = false; invalidAttempt = false; choice = value }
    func arm() { previousChoice = choice; isArmed = true; title = MacText.choose("Press shortcut… (Esc cancels)", "請按快捷鍵…（Esc 取消）") }
    @objc private func beginRecording() { window?.makeFirstResponder(self); arm() }
    override func resignFirstResponder() -> Bool {
        if isArmed { setSaved(previousChoice) }; return super.resignFirstResponder()
    }
    override func keyDown(with event: NSEvent) { if !consume(event) { super.keyDown(with: event) } }
    @discardableResult func consume(_ event: NSEvent) -> Bool {
        guard isArmed else { return false }
        if event.keyCode == 53 { setSaved(previousChoice); return true }
        if event.keyCode == 48 { setSaved(previousChoice); return false }
        record(event); return true
    }
    func record(_ event: NSEvent) {
        guard isArmed else { return }
        record(HotkeyChoice.recorded(event))
    }
    func record(_ proposed: HotkeyChoice) {
        guard isArmed else { return }
        do {
            if globalCapture { try proposed.validate() } else { try proposed.validateCustom() }
            isArmed = false; choice = proposed; invalidAttempt = false; onRecorded()
        } catch { invalidAttempt = true; title = error.localizedDescription }
    }
}

@MainActor private final class SettingsDocumentView: NSView { override var isFlipped: Bool { true } }
