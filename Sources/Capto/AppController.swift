import AppKit
import UniformTypeIdentifiers
import Carbon
import ServiceManagement
import ScreenCaptureKit
import EditorCore
import PlatformContracts
import Application
import DocumentStore
import MacPlatform
import Sparkle

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, SPUUpdaterDelegate {
    let session=EditorSession(), renderer=MacRenderer(), captureService=MacCapture(), store=ProjectStore(), hotkey=MacHotkey()
    enum RecordingState { case idle, selecting, starting, recording, stopping }
    var recordingService: any ScreenRecordingService = MacScreenRecording()
    var recordingDestination=RecordingDestination()
    private var settingsController: SettingsWindowController?
    private(set) var recordingState: RecordingState = .idle
    var recordingProtectionConfirmation: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    var recordingSystemAudio=false { didSet { recordingAudioButton?.state = recordingSystemAudio ? .on : .off } }
    private(set) var recordingAudioButton: NSButton?
    let recordingInfoView=RecordingInfoView(frame:.zero)
    private var recordingInfoHeight: NSLayoutConstraint?
    private(set) var lastRecording: CompletedRecording?
    private var activeRecordingOptions=ScreenRecordingOptions()
    private let recordingStopHotkey=MacHotkey()
    lazy var registerRecordingStopShortcut: () throws -> Void = { [weak self] in
        guard let self, let choice = self.stopShortcut else { return }
        try self.recordingStopHotkey.registerRecordingStop(choice: choice) { [weak self] in
            guard self?.settingsController?.consumeRegisteredShortcut(choice) != true else { return }; self?.stopRecording()
        }
    }
    lazy var unregisterRecordingStopShortcut: () -> Void = { [weak self] in self?.recordingStopHotkey.unregister() }
    private var recordingShortcutNotice=""
    var recordingFileRevealer: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    lazy var recordingCompletionPresenter: () -> Void = { [weak self] in
        guard let self, self.window != nil else { return }; self.showEditorPage(); self.showWindow()
    }
    var recordingRegionSelector: (() async throws -> RecordingRegion)?
    private var recordingButton: NSButton?
    private var recordingTimer: Timer?
    private var recordingStarted: Date?
    private var recordingActive: Bool { recordingState != .idle }
    var clipboard=MacClipboard()
    var annotationClipboard=MacAnnotationClipboard()
    private var annotationPasteSequence: (documentID: UUID, clipboardChangeCount: Int, count: Int)?
    var replacementConfirmation: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    lazy var recovery=RecoveryStore(root:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Capto/Recovery",isDirectory:true))
    lazy var restartStore=RestartStore(root:recovery.root.deletingLastPathComponent().appendingPathComponent("Restart",isDirectory:true))
    let relaunchService: any AppRelaunchService=MacAppRelaunch()
    var restartPrepared=false
    private lazy var updateController=SPUStandardUpdaterController(updaterDelegate:self,userDriverDelegate:nil)
    private var postponedUpdate: (() -> Void)?
    private var updateInstallInProgress=false
    private var updateSnapshot: UUID?
    private var updateWindowWasVisible=false
    private var updateCleanupBlocked=false
    private var editorPage: NSView!
    let recoveryIndex=RecoveryIndexView(frame:.zero)
    private(set) var recoveryThumbnailTask: Task<Void,Never>?
    private var deletedActiveRecovery: UUID?
    var recoveryDeletionConfirmation: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    var restartButton: NSButton?
    private var newBlankButton: NSButton?
    private var documentControls: [NSControl] = []
    var window: NSWindow!
    lazy var canvas=CanvasView(session:session,renderer:renderer)
    let scroll=NSScrollView(), statusLabel=NSTextField(labelWithString:"準備就緒"), sizeLabel=NSTextField(labelWithString:""), zoomMenu=NSPopUpButton(), formatMenu=NSPopUpButton()
    let toolSidebar = ToolSidebar()
    var stylePreferences = UserDefaults.standard
    private lazy var recentAnnotationColors = RecentAnnotationColors(defaults: stylePreferences)
    let cropBar = CropBar(frame:.zero)
    private var cropReturnTool: Tool = .arrow
    var statusItem: NSStatusItem!
    var projectURL: URL?
    var recoveryTimer: Timer?
    var pendingTextRecovery=false
    var busy=false { didSet { restartButton?.isEnabled = !busy && !restartPrepared && !recordingActive; if recordingState == .idle { recordingButton?.isEnabled = !busy }; captureButton?.isEnabled = !busy && !recordingActive; capturePopup?.isEnabled = !busy && !recordingActive; newBlankButton?.isEnabled = !busy } }
    var undoItem: NSMenuItem!, redoItem: NSMenuItem!
    var toolItems: [Tool:NSMenuItem]=[:]
    var capturePopup: NSPopUpButton!
    var captureButton: NSButton?
    var lastCaptureMode: CaptureMode = .region { didSet { updateCaptureModeLabel() } }
    var shadowEnabled=true
    private var permissionNotice: NSWindow?
    private var lastPermissionNotice=Date.distantPast
    private var captureHotkeyChoice: HotkeyChoice?
    private var captureHotkeyRegistered = false
    var shortcutPreferences = ShortcutPreferences()
    private var toolShortcuts: [Tool: HotkeyChoice] = [:]
    private var toolShortcutMonitor: Any?
    private var stopShortcut: HotkeyChoice? { shortcutPreferences.recordingStop }
    private lazy var captureSound: NSSound? = Bundle.main.url(forResource:"Capture",withExtension:"wav").flatMap { NSSound(contentsOf:$0,byReference:true) }
    private var workspaceActivationObserver: NSObjectProtocol?
    private var permissionProbeInFlight=false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Use the bundled artwork even when LaunchServices still caches an older icon.
        if let iconName=Bundle.main.object(forInfoDictionaryKey:"CFBundleIconFile") as? String,
           let iconURL=Bundle.main.resourceURL?.appendingPathComponent(iconName),
           let icon=NSImage(contentsOf:iconURL) {
            NSApp.applicationIconImage=icon
        }
        buildMenus(); buildWindow(); restorePreferences(); buildStatusItem(); configureSavedHotkey()
        _=updateController
        captureService.fallbackForegroundApplication=NSWorkspace.shared.frontmostApplication
        workspaceActivationObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] notification in
            guard let app=notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.captureService.fallbackForegroundApplication=app }
        }
        configureLoginLaunch()
        let event=NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin=event?.eventID == AEEventID(kAEOpenApplication) && event?.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !launchedAtLogin { showWindow() }
        window.contentView?.layoutSubtreeIfNeeded()
        canvas.resizeCanvas()
        let pendingUpdateToken: UUID?
        do { pendingUpdateToken=try restartStore.pendingUpdate() }
        catch {
            pendingUpdateToken=nil
            statusLabel.stringValue="更新恢復標記無法讀取；原始快照仍保留。"
            showError(error)
        }
        if let token=pendingUpdateToken {
            restoreAfterRestart(token,fromUpdate:true)
        }
        else if let index=CommandLine.arguments.firstIndex(of:"--resume-restart"),
           CommandLine.arguments.indices.contains(index+1),let token=UUID(uuidString:CommandLine.arguments[index+1]) {
            restoreAfterRestart(token)
        }
        else if CommandLine.arguments.contains("--smoke-fixture") { loadFixture() }
        else {
            do { try recovery.enforceLimit(); let works=try recovery.works()
                if !works.isEmpty { statusLabel.stringValue="有 \(works.count) 份恢復工作 · 按上方「恢復工作」查看" }
            } catch { showError(error) }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationDidBecomeActive(_ notification: Notification) { if window?.isVisible == true { checkCapturePermissionOnEntry() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !recordingActive else { showRecordingProtection(); return .terminateCancel }
        return (restartPrepared || updateInstallInProgress || checkpoint()) ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender === window ? checkpoint() : true }
    func windowWillClose(_ notification: Notification) { if let panel=permissionNotice, notification.object as? NSWindow === panel { permissionNotice=nil } }
    func windowDidBecomeKey(_ notification: Notification) { if notification.object as? NSWindow === window { checkCapturePermissionOnEntry() } }
    func windowDidResize(_ notification: Notification) { window.contentView?.layoutSubtreeIfNeeded(); canvas.resizeCanvas() }
    func application(_ sender: NSApplication, openFiles filenames: [String]) { if let path=filenames.first { openURL(URL(fileURLWithPath:path)) }; sender.reply(toOpenOrPrint:.success) }

    private func button(_ title: String,_ action: Selector,_ symbol: String? = nil) -> EditorButton {
        let b=EditorButton(title:title,target:self,action:action); b.setAccessibilityLabel(title); b.toolTip=title
        if let symbol { b.image=NSImage(systemSymbolName:symbol,accessibilityDescription:title); b.imagePosition = .imageLeading }
        return b
    }
    private func row(_ views: [NSView], spacing: CGFloat=8) -> NSStackView {
        let stack=NSStackView(views:views); stack.orientation = .horizontal; stack.spacing=spacing; stack.alignment = .centerY; return stack
    }
    private func label(_ title: String) -> NSTextField { let v=NSTextField(labelWithString:title); v.font = .systemFont(ofSize:10); v.textColor = .secondaryLabelColor; return v }
    private func spacer() -> NSView { let v=NSView(); v.setContentHuggingPriority(.defaultLow,for:.horizontal); return v }
    func buildWindow() {
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1180,height:780),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="Capto"; window.minSize=NSSize(width:840,height:600); window.center(); window.delegate=self; window.isReleasedWhenClosed=false
        window.appearance=NSAppearance(named:.darkAqua)
        window.titlebarAppearsTransparent=true; window.backgroundColor=EditorTheme.panel
        window.setFrameAutosaveName("CaptoEditor")
        let container=NSView(); window.contentView=container
        let root=NSView(); editorPage=root; root.wantsLayer=true; root.layer?.backgroundColor=EditorTheme.panel.cgColor
        for page in [root,recoveryIndex] {
            page.translatesAutoresizingMaskIntoConstraints=false; container.addSubview(page)
            NSLayoutConstraint.activate([page.leadingAnchor.constraint(equalTo:container.leadingAnchor),page.trailingAnchor.constraint(equalTo:container.trailingAnchor),page.topAnchor.constraint(equalTo:container.topAnchor),page.bottomAnchor.constraint(equalTo:container.bottomAnchor)])
        }
        recoveryIndex.isHidden=true
        recoveryIndex.onBack={ [weak self] in self?.showEditorPage() }
        recoveryIndex.onOpen={ [weak self] in self?.openRecoveredWork($0) }
        recoveryIndex.onDelete={ [weak self] in self?.deleteRecoveredWorks($0) }
        let blank=button("新增空白",#selector(newBlankCanvas),"doc.badge.plus")
        blank.iconOnly=true
        blank.isEnabled = !busy
        newBlankButton=blank
        let open=button("開啟",#selector(openFile),"folder")
        open.iconOnly=true
        let captureControls=CaptureControlsView(target:self,captureAction:#selector(captureLast),modeAction:#selector(captureChoice),recordAction:#selector(toggleRecording),audioAction:#selector(toggleRecordingAudio))
        captureButton=captureControls.capture; capturePopup=captureControls.modes
        recordingButton=captureControls.record; recordingAudioButton=captureControls.audio
        captureControls.audio.state=recordingSystemAudio ? .on : .off
        updateCaptureModeLabel()
        let top=EditorPanel()
        let restart=button("重新啟動",#selector(restartApp),"arrow.clockwise")
        restart.toolTip="保留目前工作，正常結束並重新開啟 Capto"; restartButton=restart
        let save=button("儲存專案",#selector(saveProject),"square.and.arrow.down"); save.iconOnly=true
        restart.iconOnly=true; restart.emphasis = .quiet
        let restore=button("恢復工作",#selector(restoreWork),"clock.arrow.circlepath")
        let topLeft=row([blank,open,restore,save,restart],spacing:6)
        let topCenter=captureControls
        let clear=button("清除畫布",#selector(discardDocument),"trash"); clear.iconOnly=true; clear.emphasis = .destructive
        let copy=button("複製",#selector(copyImage),"doc.on.doc"), export=button("匯出",#selector(exportImage),"square.and.arrow.up")
        let topRight=row([copy,export,clear],spacing:6)
        for group in [topLeft,topCenter,topRight] { group.translatesAutoresizingMaskIntoConstraints=false; top.addSubview(group); group.centerYAnchor.constraint(equalTo:top.centerYAnchor).isActive=true }
        let captureCenter=topCenter.centerXAnchor.constraint(equalTo:top.centerXAnchor)
        captureCenter.priority = .defaultLow; captureCenter.isActive=true
        NSLayoutConstraint.activate([topLeft.leadingAnchor.constraint(equalTo:top.leadingAnchor,constant:14),topRight.trailingAnchor.constraint(equalTo:top.trailingAnchor,constant:-14),topLeft.trailingAnchor.constraint(lessThanOrEqualTo:topCenter.leadingAnchor,constant:-12),topCenter.trailingAnchor.constraint(lessThanOrEqualTo:topRight.leadingAnchor,constant:-12)])
        cropBar.translatesAutoresizingMaskIntoConstraints=false; top.addSubview(cropBar); cropBar.isHidden=true
        NSLayoutConstraint.activate([cropBar.leadingAnchor.constraint(equalTo:top.leadingAnchor),cropBar.trailingAnchor.constraint(equalTo:top.trailingAnchor),cropBar.topAnchor.constraint(equalTo:top.topAnchor),cropBar.bottomAnchor.constraint(equalTo:top.bottomAnchor)])
        canvas.cropChanged={ [weak self] rect in
            self?.cropBar.update(rect)
            for group in [topLeft,topCenter,topRight] { group.isHidden=rect != nil }
        }
        canvas.cropFinished={ [weak self] in
            guard let self else { return }; self.chooseTool(self.cropReturnTool)
        }
        cropBar.onSize={ [weak self] width,height in self?.canvas.setCropSize(width:width,height:height) }
        cropBar.onApply={ [weak self] in self?.canvas.applyCrop() }
        cropBar.onCancel={ [weak self] in self?.canvas.cancelCrop() }
        cropBar.onFocusCanvas={ [weak self] in guard let self else { return }; self.window.makeFirstResponder(self.canvas) }
        let sidebar = toolSidebar
        toolSidebar.onToolSelected = { [weak self] in self?.chooseTool($0) }
        toolSidebar.onStyleChanged = { [weak self] in self?.applyToolStyle($0) }
        toolSidebar.onColorChosen = { [weak self] in self?.applyToolStyle($0, recordsColor: true) }
        scroll.hasVerticalScroller=true; scroll.hasHorizontalScroller=true; scroll.autohidesScrollers=true; scroll.drawsBackground=true; scroll.backgroundColor=EditorTheme.canvas; scroll.documentView=canvas
        zoomMenu.addItems(withTitles:["適合視窗","25%","50%","100%","150%","200%","400%"]); zoomMenu.target=self; zoomMenu.action=#selector(zoomChanged)
        formatMenu.addItems(withTitles:["PNG","JPEG"])
        let drag=DragHandle(title:"拖出成品",target:nil,action:nil); drag.image=NSImage(systemSymbolName:"hand.draw",accessibilityDescription:nil); drag.setAccessibilityLabel("拖出成品圖片"); drag.toolTip="拖到 Finder 或接受圖片的 App"; drag.imageProvider={ [weak self] in guard let self else { return Data() }; guard self.canvas.finishTextEditing() else { throw ServiceError.cancelled }; return try self.session.output(using:self.renderer).data }; drag.onError={ [weak self] in self?.showError($0) }
        for menu in [zoomMenu,formatMenu] { menu.controlSize = .small; menu.font = .systemFont(ofSize:11,weight:.medium) }
        zoomMenu.setAccessibilityLabel("畫布縮放"); formatMenu.setAccessibilityLabel("匯出格式")
        let resize=button("尺寸",#selector(resizeImage),"arrow.up.left.and.arrow.down.right")
        documentControls=[save,copy,export,clear,resize,drag]
        documentControls.forEach { $0.isEnabled = session.document != nil }
        let bottom=EditorPanel(),bottomLeft=row([zoomMenu,formatMenu]),bottomRight=row([sizeLabel,resize])
        let statusBar=EditorPanel(); statusBar.translatesAutoresizingMaskIntoConstraints=false; root.addSubview(statusBar)
        statusLabel.translatesAutoresizingMaskIntoConstraints=false; statusBar.addSubview(statusLabel)
        NSLayoutConstraint.activate([statusBar.leadingAnchor.constraint(equalTo:root.leadingAnchor),statusBar.trailingAnchor.constraint(equalTo:root.trailingAnchor),statusBar.bottomAnchor.constraint(equalTo:root.bottomAnchor),statusBar.heightAnchor.constraint(equalToConstant:24),statusLabel.leadingAnchor.constraint(equalTo:statusBar.leadingAnchor,constant:14),statusLabel.trailingAnchor.constraint(lessThanOrEqualTo:statusBar.trailingAnchor,constant:-14),statusLabel.centerYAnchor.constraint(equalTo:statusBar.centerYAnchor)])
        for group in [bottomLeft,drag,bottomRight] { group.translatesAutoresizingMaskIntoConstraints=false; bottom.addSubview(group); group.centerYAnchor.constraint(equalTo:bottom.centerYAnchor).isActive=true }
        NSLayoutConstraint.activate([bottomLeft.leadingAnchor.constraint(equalTo:bottom.leadingAnchor,constant:10),bottomLeft.trailingAnchor.constraint(lessThanOrEqualTo:drag.leadingAnchor,constant:-16),drag.centerXAnchor.constraint(equalTo:bottom.centerXAnchor),bottomRight.trailingAnchor.constraint(equalTo:bottom.trailingAnchor,constant:-14),drag.trailingAnchor.constraint(lessThanOrEqualTo:bottomRight.leadingAnchor,constant:-16)])
        statusLabel.textColor=EditorTheme.muted; sizeLabel.textColor=EditorTheme.muted
        statusLabel.font = .systemFont(ofSize:10); statusLabel.lineBreakMode = .byTruncatingMiddle; statusLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal); sizeLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        recordingInfoView.onReveal={ [weak self] in self?.revealRecording() }
        recordingInfoView.onDragError={ [weak self] error in self?.statusLabel.stringValue=error.localizedDescription }
        recordingInfoHeight=recordingInfoView.heightAnchor.constraint(equalToConstant:0)
        for view in [top,recordingInfoView,sidebar,scroll,bottom] { view.translatesAutoresizingMaskIntoConstraints=false; root.addSubview(view) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo:root.topAnchor),top.leadingAnchor.constraint(equalTo:root.leadingAnchor),top.trailingAnchor.constraint(equalTo:root.trailingAnchor),top.heightAnchor.constraint(equalToConstant:64),
            recordingInfoView.topAnchor.constraint(equalTo:top.bottomAnchor),recordingInfoView.leadingAnchor.constraint(equalTo:root.leadingAnchor),recordingInfoView.trailingAnchor.constraint(equalTo:root.trailingAnchor),recordingInfoHeight!,
            bottom.bottomAnchor.constraint(equalTo:statusBar.topAnchor),bottom.leadingAnchor.constraint(equalTo:root.leadingAnchor),bottom.trailingAnchor.constraint(equalTo:root.trailingAnchor),bottom.heightAnchor.constraint(equalToConstant:52),
            sidebar.topAnchor.constraint(equalTo:recordingInfoView.bottomAnchor),sidebar.bottomAnchor.constraint(equalTo:bottom.topAnchor),sidebar.leadingAnchor.constraint(equalTo:root.leadingAnchor),sidebar.widthAnchor.constraint(equalToConstant:ToolSidebar.panelWidth),
            scroll.topAnchor.constraint(equalTo:recordingInfoView.bottomAnchor),scroll.bottomAnchor.constraint(equalTo:bottom.topAnchor),scroll.leadingAnchor.constraint(equalTo:sidebar.trailingAnchor),scroll.trailingAnchor.constraint(equalTo:root.trailingAnchor)
        ])
        canvas.selectionChanged = { [weak self] id in
            guard let self else { return }
            if let object = self.session.document?.objects.first(where: { $0.id == id }) {
                self.canvas.style = object.style
            }
            self.updateToolSidebar()
        }
        canvas.changed={ [weak self] in self?.didEdit() }; canvas.onError={ [weak self] in self?.showError($0) }; canvas.status={ [weak self] in self?.statusLabel.stringValue=$0 }
        canvas.annotationCreated = { [weak self] object in
            if object.tool.usesColor { self?.recentAnnotationColors.record(object.style.color) }
        }
        canvas.importURL={ [weak self] in self?.openURL($0) }; canvas.copySelection={ [weak self] in self?.copySelection() }; canvas.pasteContent={ [weak self] in self?.pasteContent() }
        canvas.textChanged={ [weak self] in
            guard let self else { return }
            self.deletedActiveRecovery=nil; self.pendingTextRecovery=true; self.window.isDocumentEdited=self.canvas.recoveryProject()?.document != self.session.savedDocument; self.scheduleRecovery()
        }
        canvas.resizeCanvas(); chooseTool(.arrow)
    }
    private func buildMenus() {
        let main=NSMenu(); NSApp.mainMenu=main
        func menu(_ title: String) -> NSMenu { let item=NSMenuItem(title:title,action:nil,keyEquivalent:""); let sub=NSMenu(title:title); item.submenu=sub; main.addItem(item); return sub }
        func add(_ m: NSMenu,_ title: String,_ action: Selector,_ key: String="",_ flags: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let item=NSMenuItem(title:title,action:action,keyEquivalent:key); item.keyEquivalentModifierMask=flags; item.target=target ?? self; m.addItem(item); return item
        }
        let app=menu("Capto"); _=add(app,"關於 Capto",#selector(about)); _=add(app,"設定…",#selector(showSettings),","); _=add(app,"登入時啟動",#selector(toggleLoginLaunch)); _=add(app,"檢查更新…",#selector(checkForUpdates)); _=add(app,"繼續安裝更新",#selector(continueUpdate)); _=add(app,"重新啟動 Capto",#selector(restartApp)); _=add(app,"結束 Capto",#selector(NSApplication.terminate(_:)),"q",target:NSApp)
        let file=menu("檔案")
        _=add(file,"新增空白畫布",#selector(newBlankCanvas))
        _=add(file,"開啟圖片／專案…",#selector(openFile),"o"); _=add(file,"儲存可編輯專案…",#selector(saveProject),"s"); _=add(file,"另存專案…",#selector(saveProjectAs),"s",[.command,.shift]); _=add(file,"匯出圖片…",#selector(exportImage),"e"); file.addItem(.separator()); _=add(file,"恢復工作…",#selector(restoreWork)); _=add(file,"開啟恢復資料夾",#selector(openRecoveryFolder)); _=add(file,"關閉視窗",#selector(closeWindow),"w")
        let edit=menu("編輯"); undoItem=add(edit,"還原",#selector(undoDocument),"z"); redoItem=add(edit,"重做",#selector(redoDocument),"z",[.command,.shift]); edit.addItem(.separator())
        for (title,selector,key) in [("剪下",#selector(NSText.cut(_:)),"x"),("複製",#selector(NSText.copy(_:)),"c"),("貼上",#selector(NSText.paste(_:)),"v"),("全選",#selector(NSText.selectAll(_:)),"a")] { let item=add(edit,title,selector,key); item.target=nil }
        _=add(edit,"複製圖片",#selector(copyImage),"c",[.command,.shift]); _=add(edit,"貼上圖片",#selector(pasteImage),"v",[.command,.shift]); _=add(edit,"複製物件",#selector(duplicateObject),"d"); _=add(edit,"刪除物件",#selector(deleteObject)); _=add(edit,"移到最前",#selector(bringForward)); _=add(edit,"移到最後",#selector(sendBackward))
        let tools=menu("工具")
        toolShortcuts = Dictionary(uniqueKeysWithValues: shortcutPreferences.tools.compactMap { key, choice in Tool(rawValue:key).map { ($0, choice) } })
        for tool in Tool.available {
            let choice = toolShortcuts[tool]
            let item=add(tools,tool.title,#selector(selectToolItem),choice?.menuKey ?? "",choice?.flags ?? [])
            item.representedObject=tool.rawValue; toolItems[tool]=item
        }
        if toolShortcutMonitor == nil {
            toolShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.window?.isKeyWindow == true, self.window?.firstResponder === self.canvas,
                      !self.busy, !self.updateInstallInProgress, self.recoveryIndex.isHidden,
                      let tool = self.toolShortcuts.first(where: { $0.value.matches(event) })?.key else { return event }
                self.chooseTool(tool); return nil
            }
        }
        tools.addItem(.separator()); _=add(tools,"工具快捷鍵設定…",#selector(toolKeySettings)); _=add(tools,"編輯所選文字…",#selector(editSelectedText)); _=add(tools,"套用裁剪",#selector(applyCrop)); _=add(tools,"以尺寸裁剪…",#selector(cropDimensions)); _=add(tools,"調整圖片尺寸…",#selector(resizeImage)); _=add(tools,"順時針旋轉 90°",#selector(rotateRight)); _=add(tools,"逆時針旋轉 90°",#selector(rotateLeft)); _=add(tools,"旋轉 180°",#selector(rotateHalf))
        let capture=menu("擷取"); _=add(capture,"十字框選區域錄影…",#selector(startRecording)); _=add(capture,"停止錄影",#selector(stopRecording),"5",[.command,.shift]); _=add(capture,"開啟錄影所在資料夾",#selector(revealRecording)); _=add(capture,"十字框選速拍",#selector(captureRegion)); _=add(capture,"十字框選並開啟編輯器",#selector(captureRegionToEditor)); _=add(capture,"全螢幕速拍",#selector(captureDisplay),"2",[.command,.control]); _=add(capture,"視窗速拍…",#selector(captureWindow),"3",[.command,.control]); _=add(capture,"包含視窗陰影",#selector(toggleShadow)); _=add(capture,"開啟螢幕錄製權限設定",#selector(openPermissions))
        refreshShortcutMenus()
        let view=menu("顯示"); _=add(view,"放大",#selector(zoomIn),"+"); _=add(view,"縮小",#selector(zoomOut),"-"); _=add(view,"實際大小",#selector(actualSize),"0"); _=add(view,"適合視窗",#selector(fitImage),"9")
    }
    private func buildStatusItem() {
        statusItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength); statusItem.button?.image=NSImage(systemSymbolName:"viewfinder",accessibilityDescription:"Capto")
        let menu=NSMenu(); for (title,action) in [("十字框選區域錄影…",#selector(startRecording)),("停止錄影",#selector(stopRecording)),("開啟錄影所在資料夾",#selector(revealRecording)),("顯示編輯器",#selector(showWindow)),("十字框選速拍",#selector(captureRegion)),("十字框選並編輯",#selector(captureRegionToEditor)),("檢查更新…",#selector(checkForUpdates)),("繼續安裝更新",#selector(continueUpdate)),("設定…",#selector(showSettings)),("結束 Capto",#selector(NSApplication.terminate(_:)))] { let item=NSMenuItem(title:title,action:action,keyEquivalent:""); item.target=action == #selector(NSApplication.terminate(_:)) ? NSApp : self; if action == #selector(stopRecording) { item.keyEquivalent=stopShortcut?.menuKey ?? ""; item.keyEquivalentModifierMask=stopShortcut?.flags ?? [] }; menu.addItem(item) }; statusItem.menu=menu
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(stopRecording) { return recordingState == .recording && settingsController?.isRecordingShortcut != true }
        if menuItem.action == #selector(selectToolItem), NSApp.keyWindow?.firstResponder is NSText { return false }
        if menuItem.action == #selector(selectToolItem), NSApp.keyWindow !== window { return false }
        if menuItem.action == #selector(revealRecording) { return lastRecording != nil && !recordingActive }
        if menuItem.action == #selector(startRecording) { return !recordingActive && !busy && !updateInstallInProgress }
        let captureActions: [Selector] = [#selector(captureRegion),#selector(captureRegionToEditor),#selector(captureDisplay),#selector(captureWindow),#selector(restartApp)]
        if recordingActive, let action=menuItem.action, captureActions.contains(action) { return false }
        if menuItem.action == #selector(continueUpdate) {
            menuItem.title=updateCleanupBlocked ? "重試更新恢復處理…" : "繼續安裝更新"
            return updateCleanupBlocked || (postponedUpdate != nil && !updateInstallInProgress)
        }
        if updateInstallInProgress { return false }
        if !recoveryIndex.isHidden {
            let editorActions: [Selector] = [#selector(undoDocument),#selector(redoDocument),#selector(copyImage),#selector(pasteImage),#selector(duplicateObject),#selector(deleteObject),#selector(bringForward),#selector(sendBackward),#selector(editSelectedText),#selector(selectToolItem),#selector(saveProject),#selector(saveProjectAs),#selector(exportImage),#selector(discardDocument),#selector(resizeImage),#selector(rotateLeft),#selector(rotateRight),#selector(rotateHalf),#selector(applyCrop),#selector(fitImage),#selector(zoomIn),#selector(zoomOut),#selector(actualSize),#selector(cropDimensions)]
            if let action=menuItem.action, editorActions.contains(action) { return false }
        }
        if menuItem.action == #selector(checkForUpdates) { return !busy && updateController.updater.canCheckForUpdates }
        if menuItem === undoItem, let text=NSApp.keyWindow?.firstResponder as? NSTextView { menuItem.title="還原文字"; return text.undoManager?.canUndo ?? false }
        if menuItem === redoItem, let text=NSApp.keyWindow?.firstResponder as? NSTextView { menuItem.title="重做文字"; return text.undoManager?.canRedo ?? false }
        if menuItem === undoItem { menuItem.title="還原"+(session.history?.undoName ?? ""); return session.history?.undoName != nil }
        if menuItem === redoItem { menuItem.title="重做"+(session.history?.redoName ?? ""); return session.history?.redoName != nil }
        if menuItem.action == #selector(toggleShadow) { menuItem.state=shadowEnabled ? .on : .off }
        if menuItem.action == #selector(toggleLoginLaunch) { menuItem.state=SMAppService.mainApp.status == .enabled ? .on : .off }
        if menuItem.action == #selector(selectToolItem),let raw=menuItem.representedObject as? String { menuItem.state=canvas.tool.rawValue == raw ? .on : .off }
        let documentActions: [Selector]=[#selector(copyImage),#selector(exportImage),#selector(saveProject),#selector(saveProjectAs),#selector(resizeImage),#selector(rotateRight),#selector(rotateLeft),#selector(rotateHalf),#selector(cropDimensions),#selector(applyCrop)]
        if documentActions.contains(menuItem.action ?? #selector(about)) { return session.document != nil && !busy }
        return !busy
    }
    func showError(_ error: Error) { if let e=error as? ServiceError, case .cancelled=e { return }; let alert=NSAlert(error:error); alert.runModal() }
    @objc func checkForUpdates() {
        guard !busy, !updateInstallInProgress else { return }
        updateController.updater.checkForUpdates()
    }
    @objc func continueUpdate() {
        if updateCleanupBlocked { resetFailedUpdateInstallation() }
        else { prepareUpdateInstallation() }
    }

    /// Sparkle invokes this immediately before the user-approved install/relaunch.
    /// Returning true holds the install until the latest editor state is durable.
    @objc(updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:)
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        postponedUpdate=installHandler
        prepareUpdateInstallation()
        return true
    }

    private func prepareUpdateInstallation() {
        guard let installHandler=postponedUpdate, !updateInstallInProgress else { return }
        guard !recordingActive else { statusLabel.stringValue="請先停止錄影並完成寫檔，再繼續安裝更新。"; return }
        guard !busy else { statusLabel.stringValue="目前仍在處理工作；完成後請選「繼續安裝更新」。"; return }
        // Finishing inline text can change the document, so checkpoint afterwards.
        guard checkpoint() else { statusLabel.stringValue="無法保存目前工作；更新已延後。"; return }
        do {
            let token=try restartStore.prepare(project:session.stored(),projectURL:projectURL,isDirty:session.isDirty)
            try restartStore.markPendingUpdate(token)
            updateSnapshot=token
            updateInstallInProgress=true
            busy=true
            statusLabel.stringValue="已保存目前工作，正在安裝更新…"
            updateWindowWasVisible=window.isVisible
            window.orderOut(nil)
            postponedUpdate=nil
            // Sparkle's postponed callback must return before resuming installation.
            DispatchQueue.main.async { installHandler() }
        } catch {
            statusLabel.stringValue="無法保存更新快照；更新已延後。"
            showError(error)
        }
    }

    @objc(updater:didAbortWithError:)
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        if updateInstallInProgress { resetFailedUpdateInstallation() }
    }

    private func resetFailedUpdateInstallation() {
        if let token=updateSnapshot {
            do { try restartStore.clearPendingUpdate(token) }
            catch {
                updateCleanupBlocked=true
                statusLabel.stringValue="無法清除更新恢復標記；編輯暫停，請重試。"
                showError(error)
                return
            }
        }
        updateSnapshot=nil
        updateInstallInProgress=false
        updateCleanupBlocked=false
        postponedUpdate=nil
        busy=false
        if updateWindowWasVisible { window?.makeKeyAndOrderFront(nil) }
        updateWindowWasVisible=false
    }
    @objc func restartApp() {
        guard !recordingActive else { showRecordingProtection(); return }
        guard !busy,!restartPrepared,checkpoint() else { return }
        do {
            let token=try restartStore.prepare(project:session.stored(),projectURL:projectURL,isDirty:session.isDirty)
            try relaunchService.scheduleRelaunch(bundleURL:Bundle.main.bundleURL,token:token)
            restartPrepared=true; restartButton?.isEnabled=false
            statusLabel.stringValue="重新啟動中…"
            NSApp.terminate(nil)
        } catch { showError(error) }
    }
    private func restoreAfterRestart(_ token: UUID, fromUpdate: Bool = false) {
        do {
            let loaded=try restartStore.load(token)
            if let project=loaded.project {
                let image=try ImageCodec.decode(project.source)
                guard image.width == project.document.sourceWidth,image.height == project.document.sourceHeight else { throw ModelError.invalidDocument }
                try session.open(project); projectURL=loaded.state.projectURL
                if loaded.state.isDirty { session.markUnsaved() }
                canvas.refresh(); fitImage(); updateStatus()
                guard checkpoint() else { return }
            }
            statusLabel.stringValue=(fromUpdate ? "更新後已恢復" : "已重新啟動")+" · "+(session.document?.name ?? "準備就緒")
            if fromUpdate { try restartStore.clearPendingUpdate(token) }
            try? restartStore.finish(token)
        } catch { showError(error) }
    }
    private func perform(_ body: () throws -> Void) { do { try body() } catch { showError(error) } }
    func didEdit() {
        deletedActiveRecovery=nil; canvas.refresh(); updateStatus(); updateToolSidebar(); scheduleRecovery()
    }
    private func scheduleRecovery() {
        recoveryTimer?.invalidate()
        recoveryTimer=Timer.scheduledTimer(withTimeInterval:0.8,repeats:false) { [weak self] _ in MainActor.assumeIsolated { _=self?.checkpoint(commitText:false) } }
    }
    func updateStatus() {
        documentControls.forEach { $0.isEnabled = session.document != nil }
        if let d=session.document { window.title="\(d.name) — Capto"; window.isDocumentEdited=session.isDirty; statusLabel.stringValue=d.name; sizeLabel.stringValue="\(d.outputWidth) × \(d.outputHeight) px" }
    }
    @discardableResult func checkpoint(commitText: Bool = true, forceRecovery: Bool = false) -> Bool {
        if commitText, !canvas.finishTextEditing() { return false }
        recoveryTimer?.invalidate(); guard forceRecovery || session.isDirty || pendingTextRecovery, let p=canvas.recoveryProject() else { return true }
        if !forceRecovery, deletedActiveRecovery == p.document.id { return true }
        do { try saveRecovery(p); pendingTextRecovery=false; return true } catch { showError(error); return false }
    }
    /// All incoming documents must pass this gate before replacing the session/history.
    func prepareDocumentReplacement(_ action: String) throws -> Bool {
        guard session.document != nil else { return canvas.finishTextEditing() }
        let alert=NSAlert(); alert.alertStyle = .warning
        alert.messageText="\(action)會替換整張圖片，是否繼續？"
        alert.informativeText="目前的圖片及所有標註會被替換，⌘Z 無法還原這次替換。繼續前會先保留本機恢復點；之後可從上方「恢復工作」找回目前內容。"
        alert.addButton(withTitle:"取消").keyEquivalent="\r"
        alert.addButton(withTitle:"保留恢復點並替換").keyEquivalent=""
        guard replacementConfirmation(alert) == .alertSecondButtonReturn else { return false }
        guard canvas.finishTextEditing(), let project=session.stored() else { return false }
        // Saved projects also get a recovery copy before their history is discarded.
        try saveRecovery(project)
        recoveryTimer?.invalidate(); pendingTextRecovery=false
        return true
    }
    func openURL(_ url: URL) {
        guard !busy else { return }
        perform {
            if url.pathExtension.lowercased() == "capto" {
                let project=try store.load(url); let cg=try ImageCodec.decode(project.source)
                guard cg.width == project.document.sourceWidth,cg.height == project.document.sourceHeight else { throw ModelError.invalidDocument }
                guard try prepareDocumentReplacement("開啟專案") else { return }; try session.open(project); projectURL=url
            } else {
                let image=try ImageCodec.importImage(Data(contentsOf:url)); guard try prepareDocumentReplacement("開啟／拖入圖片") else { return }; try session.open(image,name:url.deletingPathExtension().lastPathComponent); projectURL=nil
            }
            canvas.selected=nil; canvas.refresh(); fitImage(); updateStatus(); _=checkpoint(); showEditorPage(); showWindow()
        }
    }
    @objc func newBlankCanvas() { createBlankCanvas(activateWindow: true) }

    func createBlankCanvas(activateWindow: Bool) {
        guard !busy, !updateInstallInProgress else { return }
        perform {
            let width=1200, height=900
            let creationError=ServiceError.unavailable("無法建立空白畫布。")
            guard let context=ImageCodec.context(width,height) else { throw creationError }
            context.setFillColor(CGColor(gray:1,alpha:1))
            context.fill(CGRect(x:0,y:0,width:width,height:height))
            guard let whiteImage=context.makeImage() else { throw creationError }
            let image=ImageAsset(data:try ImageCodec.encode(whiteImage),width:width,height:height)
            guard try prepareDocumentReplacement("新增空白畫布") else { return }
            canvas.cancelCrop()
            try session.open(image,name:"空白畫布")
            projectURL=nil
            canvas.selected=nil
            canvas.refresh()
            showEditorPage()
            fitImage()
            _=checkpoint()
            if activateWindow { showWindow() }
            if window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                canvas.alphaValue=0.86
                NSAnimationContext.runAnimationGroup { context in
                    context.duration=0.16
                    canvas.animator().alphaValue=1
                }
            }
        }
    }
    @objc func openFile() { let panel=NSOpenPanel(); panel.allowedContentTypes=[.png,.jpeg,.tiff,UTType(importedAs:"app.capto.project")]; panel.allowsMultipleSelection=false; panel.canChooseDirectories=false; if panel.runModal() == .OK,let url=panel.url { openURL(url) } }
    func copySelection() {
        guard !busy, canvas.finishTextEditing() else { return }
        guard let object=session.document?.objects.first(where:{$0.id == canvas.selected}) else { copyImage(); return }
        perform { try annotationClipboard.write(object); statusLabel.stringValue="已複製\(object.tool.title)標註 · ⌘V 貼上標註" }
    }
    func pasteContent() {
        guard !busy else { return }
        perform {
            guard var object=try annotationClipboard.read() else { pasteImage(); return }
            guard let documentID=session.document?.id else { throw ServiceError.unavailable("請先開啟圖片，再貼上標註。") }
            guard canvas.finishTextEditing() else { return }
            let changeCount=annotationClipboard.changeCount
            let previous=annotationPasteSequence
            let count=(previous?.documentID == documentID && previous?.clipboardChangeCount == changeCount ? previous?.count ?? 0 : 0)+1
            let offset=Double(count)*20
            object.id=UUID(); object.move(by:.init(offset,offset))
            try session.edit("貼上標註") { $0.objects.append(object); AnnotationInteraction.expandCanvas(&$0,for:object) }
            annotationPasteSequence=(documentID,changeCount,count)
            canvas.selected=object.id; didEdit(); statusLabel.stringValue="已貼上\(object.tool.title)標註"
        }
    }
    @objc func pasteImage() { guard !busy else { return }; perform { let image=try clipboard.readImage(); guard try prepareDocumentReplacement("貼上圖片") else { return }; try session.open(image,name:"貼上的影像"); projectURL=nil; canvas.selected=nil; canvas.refresh(); fitImage(); updateStatus(); _=checkpoint() } }
    @objc func copyImage() { guard canvas.finishTextEditing() else { return }; perform { try clipboard.writeImage(session.output(using:renderer)); statusLabel.stringValue="已複製成品圖片" } }
    @objc func saveProject() { writeProject(forceNew:false) }
    @objc func saveProjectAs() { writeProject(forceNew:true) }
    private func writeProject(forceNew: Bool) {
        guard canvas.finishTextEditing() else { return }
        guard let p=session.stored() else { return }
        var destination=forceNew ? nil : projectURL
        if destination == nil { let panel=NSSavePanel(); panel.allowedContentTypes=[UTType(importedAs:"app.capto.project")]; panel.nameFieldStringValue=p.document.name+".capto"; panel.message="可編輯專案包含原圖及標註；分享成品請使用匯出圖片。"; guard panel.runModal() == .OK,let url=panel.url else { return }; destination=url }
        perform {
            let preview=try renderer.renderCG(p.document,source:p.source,maxDimension:640)
            try store.save(p,preview:ImageCodec.encode(preview),to:destination!); session.markSaved(); projectURL=destination; updateStatus(); statusLabel.stringValue="專案已儲存"; try recovery.remove(id:p.document.id)
        }
    }
    @objc func exportImage() {
        guard canvas.finishTextEditing() else { return }
        guard let d=session.document else { return }
        let panel=NSSavePanel(); let format: ImageFormat=formatMenu.indexOfSelectedItem == 1 ? .jpeg : .png
        panel.allowedContentTypes=[format == .png ? .png : .jpeg]; panel.nameFieldStringValue=ImageExportFilename.make(format:format)
        let quality=NSSlider(value:d.jpegQuality,minValue:0.1,maxValue:1,target:nil,action:nil); let background=NSColorWell(); background.color=d.jpegBackground.nsColor
        if format == .jpeg { panel.accessoryView=row([NSTextField(labelWithString:"JPEG 品質"),quality,NSTextField(labelWithString:"底色"),background]); panel.accessoryView?.frame=NSRect(x:0,y:0,width:450,height:36) }
        guard panel.runModal() == .OK,let url=panel.url else { return }
        perform { var export=d; export.jpegQuality=quality.doubleValue; export.jpegBackground=Color(background.color); let result=try renderer.render(export,source:session.source,format:format); try result.data.write(to:url,options:.atomic); statusLabel.stringValue="已匯出 \(url.lastPathComponent)" }
    }
    @objc func discardDocument() {
        guard session.document != nil else { return }
        let alert=NSAlert(); alert.messageText="清除目前畫布？"; alert.informativeText="目前內容會先保存在本機恢復資料中，可從上方「恢復工作」重新開啟。"; alert.addButton(withTitle:"保留恢復點並清除"); alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn,checkpoint(forceRecovery:true) { session.clear(); updateStatus(); projectURL=nil; canvas.selected=nil; canvas.refresh(); window.title="Capto"; window.isDocumentEdited=false; statusLabel.stringValue="準備就緒"; sizeLabel.stringValue="" }
    }
    private func updateCaptureModeLabel() {
        let title: String
        switch lastCaptureMode {
        case .region: title="十字框選"
        case .display: title="全螢幕"
        case .window: title="視窗"
        }
        captureButton?.title=title
        captureButton?.toolTip="使用\(title)模式速拍"
        captureButton?.setAccessibilityLabel("\(title)速拍")
        captureButton?.image=NSImage(systemSymbolName:"viewfinder",accessibilityDescription:"\(title)速拍")
        for (index,mode) in [CaptureMode.region,.display,.window].enumerated() {
            capturePopup?.item(at:index+1)?.state = mode == lastCaptureMode ? .on : .off
        }
    }
    @objc func captureLast() { beginCapture(lastCaptureMode) }
    @objc func captureChoice() { switch capturePopup.indexOfSelectedItem { case 1: beginCapture(.region); case 2: beginCapture(.display); case 3: beginCapture(.window); default: break } }
    @objc func captureRegion() { beginCapture(.region) }
    @objc func captureRegionToEditor() { beginCapture(.region,toEditor:true) }
    @objc func captureDisplay() { beginCapture(.display) }
    @objc func captureWindow() { beginCapture(.window) }
    func beginCapture(_ mode: CaptureMode, toEditor: Bool = false) {
        guard !busy, !recordingActive else { return }
        let quiet = mode == .region && !toEditor
        if !quiet {
            do { guard try prepareDocumentReplacement("速拍到編輯器") else { return } }
            catch { showError(error); return }
        }
        let restoreTextFocus=quiet ? canvas.beginQuietCaptureFocusPreservation() : false
        busy=true; lastCaptureMode=mode; statusLabel.stringValue="準備速拍…"
        Task { @MainActor in defer { if quiet { canvas.endQuietCaptureFocusPreservation(restoreFocus:restoreTextFocus) }; busy=false }
            do {
                let request=CaptureRequest(mode,shadows:shadowEnabled)
                if quiet {
                    let image=try await captureService.capture(request)
                    try clipboard.writeImage(image)
                    // A sound is confirmation of a successful clipboard write only.
                    captureSound?.play()
                    statusLabel.stringValue="已複製十字框選圖片"
                } else {
                    try await session.capture(request,using:captureService,name:"速拍 "+DateFormatter.localizedString(from:Date(),dateStyle:.short,timeStyle:.short).replacingOccurrences(of:"/",with:"-"))
                    projectURL=nil; canvas.selected=nil; canvas.refresh(); fitImage(); updateStatus(); _=checkpoint(); showEditorPage(); showWindow()
                }
            } catch {
                if let serviceError=error as? ServiceError, case .cancelled=serviceError { statusLabel.stringValue="已取消速拍"; return }
                statusLabel.stringValue="速拍未完成"
                if let serviceError=error as? ServiceError, case .permissionDenied=serviceError { showPermissionGuidance() }
                else { showError(error) }
            }
        }
    }
    private func showRecordingProtection() {
        let alert=NSAlert(); alert.messageText="錄影尚未完成"; alert.informativeText="請先按「停止錄影」，等影片保存完成後再結束、重新啟動或安裝更新。"; alert.addButton(withTitle:"知道了"); _=recordingProtectionConfirmation(alert)
    }
    private func setRecordingState(_ state: RecordingState) {
        recordingState=state
        recordingButton?.title=state == .recording ? "停止錄影" : (state == .idle ? "區域錄影" : "處理中…")
        (recordingButton as? RecordingActionButton)?.isRecording=state == .recording
        recordingButton?.isEnabled=(state == .idle && !busy) || state == .recording
        recordingButton?.setAccessibilityLabel(recordingButton?.title ?? "區域錄影")
        recordingButton?.toolTip=state == .recording ? "停止並保存錄影 · \(recordingShortcutNotice)" : "十字框選完成後直接錄影"
        recordingAudioButton?.isEnabled=state == .idle
        captureButton?.isEnabled = !recordingActive && !busy
        capturePopup?.isEnabled = !recordingActive && !busy
        restartButton?.isEnabled = !recordingActive && !busy && !restartPrepared
        if state != .recording { recordingTimer?.invalidate(); recordingTimer=nil }
        if state == .idle || state == .stopping { unregisterRecordingStopShortcut() }
        if state == .idle {
            statusItem?.button?.toolTip="Capto"
            if let lastRecording { showRecordingInfo(title:"錄影已保存：\(lastRecording.url.lastPathComponent)",details:lastRecording.details,completed:lastRecording) }
            else { recordingInfoView.isHidden=true; recordingInfoHeight?.constant=0 }
        }
        statusItem?.button?.image=NSImage(systemSymbolName:state == .idle ? "viewfinder" : "record.circle",accessibilityDescription:state == .idle ? "Capto" : "Capto 錄影中")
    }
    private func showRecordingInfo(title: String, details: String, completed: CompletedRecording? = nil) {
        recordingInfoView.show(title:title,details:details,completed:completed)
        let needsLayout=recordingInfoView.isHidden || recordingInfoHeight?.constant != 64
        recordingInfoView.isHidden=false; recordingInfoHeight?.constant=64
        if needsLayout { window?.contentView?.layoutSubtreeIfNeeded(); if window != nil { canvas.resizeCanvas() } }
    }
    @objc func toggleRecordingAudio() {
        guard !recordingActive else { recordingAudioButton?.state=recordingSystemAudio ? .on : .off; return }
        recordingSystemAudio=recordingAudioButton?.state == .on
    }
    @objc func revealRecording() {
        guard !recordingActive, let recording=lastRecording else { return }
        guard FileManager.default.fileExists(atPath:recording.url.path) else { statusLabel.stringValue="錄影檔案已移動或刪除：\(recording.url.lastPathComponent)"; return }
        recordingFileRevealer(recording.url)
    }
    @objc func toggleRecording() { if recordingState == .recording { stopRecording() } else { startRecording() } }
    @objc func startRecording() {
        guard !busy,!recordingActive,!restartPrepared,!updateInstallInProgress else { return }
        do { activeRecordingOptions = .init(systemAudio:recordingSystemAudio,outputDirectory:try recordingDestination.directory()) }
        catch { showError(error); return }
        setRecordingState(.selecting); statusLabel.stringValue="框選錄影範圍 · Esc 取消"
        showRecordingInfo(title:"框選錄影範圍 · Esc 取消",details:activeRecordingOptions.systemAudio ? "系統聲音 · 完成框選即錄影" : "靜音 · 完成框選即錄影")
        recordingService.onFailure={ [weak self] error in
            guard let self else { return }; self.setRecordingState(.idle); self.statusLabel.stringValue="錄影中斷；未保存未完成影片"; self.showError(error)
        }
        Task { @MainActor [self] in
            do {
                let region: RecordingRegion
                if let recordingRegionSelector { region=try await recordingRegionSelector() } else { region=try await captureService.selectRecordingRegion() }
                setRecordingState(.starting); statusLabel.stringValue="正在開始錄影…"
                recordingShortcutNotice=stopShortcut.map { $0.display + " 停止並保存" } ?? "請按停止錄影"
                do { try registerRecordingStopShortcut() }
                catch { recordingShortcutNotice=(stopShortcut?.display ?? "快捷鍵") + " 無法使用；請按停止錄影" }
                try await recordingService.start(region:region,options:activeRecordingOptions)
                recordingStarted=Date(); setRecordingState(.recording); updateRecordingStatus()
                recordingTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.updateRecordingStatus() } }
            } catch {
                setRecordingState(.idle)
                if let e=error as? ServiceError, case .cancelled=e { statusLabel.stringValue="已取消錄影"; return }
                statusLabel.stringValue="錄影未開始"
                if let e=error as? ServiceError, case .permissionDenied=e { showPermissionGuidance() } else { showError(error) }
            }
        }
    }
    private func updateRecordingStatus() {
        guard recordingState == .recording else { return }
        let seconds=Int(Date().timeIntervalSince(recordingStarted ?? Date()))
        let text=String(format:"錄影中 %02d:%02d",seconds/60,seconds%60)
        showRecordingInfo(title:text,details:"\(activeRecordingOptions.systemAudio ? "系統聲音" : "靜音") · \(recordingShortcutNotice)")
        statusLabel.stringValue=text; statusItem?.button?.toolTip=text
    }
    @objc func stopRecording() {
        guard recordingState == .recording else { return }
        setRecordingState(.stopping); statusLabel.stringValue="正在完成影片寫檔…"
        showRecordingInfo(title:"正在保存錄影…",details:"保存至：\(activeRecordingOptions.outputDirectory?.path ?? "下載資料夾")")
        Task { @MainActor in
            do {
                let url=try await recordingService.stop()
                lastRecording=await CompletedRecording.read(url:url,systemAudio:activeRecordingOptions.systemAudio)
                setRecordingState(.idle)
                recordingCompletionPresenter()
                statusLabel.stringValue="錄影已保存：\(url.lastPathComponent)"

            } catch { setRecordingState(.idle); statusLabel.stringValue="錄影保存失敗"; showError(error) }
        }
    }
    private func showPermissionGuidance() {
        guard permissionNotice == nil else { return }
        lastPermissionNotice=Date()
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:470,height:150),styleMask:[.titled,.closable,.utilityWindow],backing:.buffered,defer:false)
        panel.title="螢幕錄製權限"; panel.isReleasedWhenClosed=false; panel.delegate=self
        let label=NSTextField(wrappingLabelWithString:"Capto 需要螢幕錄製權限。請在系統設定的「螢幕與系統音訊錄製」允許 Capto；剛變更權限時，請正常結束後重新開啟 App。")
        label.frame=NSRect(x:20,y:58,width:430,height:70); panel.contentView?.addSubview(label)
        let open=NSButton(title:"開啟系統設定",target:self,action:#selector(openPermissions)); open.frame=NSRect(x:295,y:16,width:150,height:30); panel.contentView?.addSubview(open)
        panel.center(); permissionNotice=panel; panel.makeKeyAndOrderFront(nil)
    }
    @objc func toggleShadow() { shadowEnabled.toggle() }
    @objc func openPermissions() { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
    @objc func selectToolItem(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let tool = Tool(rawValue: raw) { chooseTool(tool) }
    }
    func chooseTool(_ tool: Tool) {
        guard Tool.available.contains(tool) else { return }
        guard canvas.finishTextEditing() else { return }
        if tool == .crop, canvas.tool != .crop { cropReturnTool=canvas.tool }
        canvas.selected = nil
        canvas.tool = tool
        updateToolSidebar()
        window?.makeFirstResponder(canvas)
    }
    func updateToolSidebar() {
        let selected = session.document?.objects.first { $0.id == canvas.selected }
        let shortcuts = toolShortcuts.mapValues(\.display)
        toolSidebar.update(tool: canvas.tool, selected: selected, style: canvas.style, shortcuts: shortcuts, recentColors: recentAnnotationColors.colors)
    }
    private func applyToolStyle(_ style: Style, recordsColor: Bool = false) {
        guard canvas.finishTextEditing() else { updateToolSidebar(); return }
        let selection = canvas.selected
        if let id = selection {
            do {
                try session.edit("調整樣式") { document in
                    if let index = document.objects.firstIndex(where: { $0.id == id }) {
                        var object=document.objects[index]
                        if let box=object.textBox, style.fontSize != object.style.fontSize {
                            let factor=style.fontSize/object.style.fontSize
                            let width=min(16000,max(8,box.width*factor)),height=min(16000,max(8,box.height*factor))
                            object.points=[box.corners[0],Point(box.x+width,box.y+height)]
                        }
                        object.style=style
                        document.objects[index]=object.textBox == nil ? object : TextLayout.fitted(object)
                        AnnotationInteraction.expandCanvas(&document,for:document.objects[index])
                    }
                }
            } catch {
                updateToolSidebar()
                showError(error)
                return
            }
        }
        canvas.style = style
        stylePreferences.set(try? JSONEncoder().encode(style), forKey: "style")
        if recordsColor { recentAnnotationColors.record(style.color) }
        if selection == nil { updateToolSidebar() } else { didEdit() }
    }
    private func restorePreferences() {
        if let data = stylePreferences.data(forKey: "style"), let style = try? JSONDecoder().decode(Style.self, from: data),
           style.width.isFinite, (1...64).contains(style.width), style.fontSize.isFinite, (0.1...512).contains(style.fontSize),
           [style.color.r, style.color.g, style.color.b, style.color.a].allSatisfy({ $0.isFinite && (0...1).contains($0) }) {
            canvas.style = style
            if recentAnnotationColors.colors.isEmpty { recentAnnotationColors.record(style.color) }
        }
        updateToolSidebar()
    }
    @objc func undoDocument() { if let text=NSApp.keyWindow?.firstResponder as? NSTextView { text.undoManager?.undo(); return }; session.undo(); canvas.selected=nil; didEdit() }; @objc func redoDocument() { if let text=NSApp.keyWindow?.firstResponder as? NSTextView { text.undoManager?.redo(); return }; session.redo(); canvas.selected=nil; didEdit() }
    @objc func deleteObject() { canvas.deleteSelected() }
    @objc func duplicateObject() { guard canvas.finishTextEditing() else { return }; guard let id=canvas.selected else { return }; perform { try session.edit("複製物件") { d in if var o=d.objects.first(where:{$0.id == id}) { o.id=UUID(); o.move(by:.init(20,20)); d.objects.append(o); AnnotationInteraction.expandCanvas(&d,for:o); canvas.selected=o.id } }; didEdit() } }
    @objc func bringForward() { reorder(front:true) }; @objc func sendBackward() { reorder(front:false) }
    private func reorder(front: Bool) { guard canvas.finishTextEditing() else { return }; guard let id=canvas.selected else { return }; perform { try session.edit(front ? "移到最前" : "移到最後") { d in if let i=d.objects.firstIndex(where:{$0.id == id}) { let o=d.objects.remove(at:i); d.objects.insert(o,at:front ? d.objects.count : 0) } }; didEdit() } }
    @objc func editSelectedText() { guard let o=session.document?.objects.first(where:{$0.id == canvas.selected}), o.tool == .text else { return }; editText(id:o.id,point:o.points[0],tool:o.tool) }
    func editText(id: UUID?,point: Point,tool: Tool) { canvas.beginTextEditing(id:id,point:point,tool:tool) }
    @objc func applyCrop() { canvas.applyCrop() }
    @objc func cropDimensions() {
        guard canvas.finishTextEditing() else { return }
        guard let doc=session.document else { return }
        let alert=NSAlert(); alert.messageText="以輸出像素裁剪"; alert.informativeText="從目前圖片左上角指定位置與尺寸。可還原。"; alert.addButton(withTitle:"裁剪"); alert.addButton(withTitle:"取消")
        let fields=["0","0",String(doc.outputWidth),String(doc.outputHeight)].map{NSTextField(string:$0)}
        let stack=NSStackView(); stack.orientation = .vertical; for (name,field) in zip(["X","Y","寬","高"],fields) { stack.addArrangedSubview(row([NSTextField(labelWithString:name),field])) }; stack.frame=NSRect(x:0,y:0,width:300,height:130); alert.accessoryView=stack
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let v=fields.map(\.doubleValue)
        guard v.allSatisfy(\.isFinite),v[0]>=0,v[1]>=0,v[2]>=1,v[3]>=1,v[0]+v[2]<=Double(doc.outputWidth),v[1]+v[3]<=Double(doc.outputHeight) else { showError(ModelError.invalidDocument); return }
        let a=doc.sourcePoint(.init(v[0],v[1])),b=doc.sourcePoint(.init(v[0]+v[2],v[1]+v[3]))
        perform { try session.edit("裁剪"){$0.applyCrop(Rect(a,b))}; didEdit(); fitImage() }
    }
    @objc func resizeImage() {
        guard canvas.finishTextEditing() else { return }
        guard let d=session.document else { return }; let alert=NSAlert(); alert.messageText="調整實際圖片尺寸"; alert.informativeText="底圖與所有標註會一起縮放。鎖定比例時以寬度計算高度。"; alert.addButton(withTitle:"套用"); alert.addButton(withTitle:"取消")
        let width=NSTextField(string:String(d.outputWidth)),height=NSTextField(string:String(d.outputHeight)),lock=NSButton(checkboxWithTitle:"鎖定比例（以寬度為準）",target:nil,action:nil); lock.state = .on
        let stack=NSStackView(views:[row([NSTextField(labelWithString:"寬 px"),width]),row([NSTextField(labelWithString:"高 px"),height]),lock]); stack.orientation = .vertical; stack.frame=NSRect(x:0,y:0,width:320,height:100); alert.accessoryView=stack
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let w=Int(width.stringValue),let rawH=Int(height.stringValue),w>0,w<=16000,rawH>0,rawH<=16000 else { showError(ModelError.invalidDocument); return }
        let h=lock.state == .on ? Int((Double(w)*Double(d.outputHeight)/Double(d.outputWidth)).rounded()) : rawH
        perform { try session.edit("調整圖片尺寸"){$0.outputWidth=w; $0.outputHeight=h}; didEdit(); fitImage() }
    }
    @objc func rotateRight() { rotate(1) }; @objc func rotateLeft() { rotate(-1) }; @objc func rotateHalf() { rotate(2) }
    private func rotate(_ turns: Int) { guard canvas.finishTextEditing() else { return }; perform { try session.edit("旋轉"){$0.rotate(turns)}; didEdit(); fitImage() } }
    @objc func zoomChanged() { guard canvas.finishTextEditing() else { return }; if zoomMenu.indexOfSelectedItem == 0 { fitImage() } else { canvas.zoom=[0.25,0.5,1,1.5,2,4][zoomMenu.indexOfSelectedItem-1]; canvas.resizeCanvas() } }
    @objc func fitImage() { guard canvas.finishTextEditing() else { return }; guard let d=session.document else { return }; let padding=2*CanvasView.imagePadding; canvas.zoom=min(1,max(0.05,min((scroll.contentSize.width-padding)/Double(d.outputWidth),(scroll.contentSize.height-padding)/Double(d.outputHeight)))); canvas.resizeCanvas(); zoomMenu.selectItem(at:0) }
    @objc func zoomIn() { guard canvas.finishTextEditing() else { return }; canvas.zoom=min(8,canvas.zoom*1.25); canvas.resizeCanvas() }; @objc func zoomOut() { guard canvas.finishTextEditing() else { return }; canvas.zoom=max(0.05,canvas.zoom/1.25); canvas.resizeCanvas() }; @objc func actualSize() { guard canvas.finishTextEditing() else { return }; canvas.zoom=1; canvas.resizeCanvas(); zoomMenu.selectItem(at:3) }
    private func saveRecovery(_ project: StoredProject) throws {
        // A preview failure must not prevent saving the editable work.
        let preview=try? ImageCodec.encode(renderer.renderCG(project.document,source:project.source,maxDimension:480))
        try recovery.checkpoint(project,preview:preview)
        deletedActiveRecovery=nil
    }
    @objc func restoreWork() { showRecoveryIndex(activateWindow:true) }
    func showRecoveryIndex(activateWindow: Bool) {
        guard !busy, checkpoint() else { return }
        canvas.cancelCrop()
        do {
            try recovery.enforceLimit()
            try reloadRecoveryIndex()
            editorPage.isHidden=true; recoveryIndex.isHidden=false
            window.makeFirstResponder(recoveryIndex); if activateWindow { showWindow() }
        } catch { showError(error) }
    }
    func showEditorPage() {
        recoveryThumbnailTask?.cancel(); recoveryThumbnailTask=nil
        recoveryIndex.isHidden=true; editorPage.isHidden=false
        window.contentView?.layoutSubtreeIfNeeded(); canvas.resizeCanvas()
        updateStatus()
        if session.document == nil { statusLabel.stringValue="準備就緒" }
        window.makeFirstResponder(canvas)
    }
    private func reloadRecoveryIndex() throws {
        recoveryThumbnailTask?.cancel()
        let works=try recovery.works()
        let items=works.map { work in
            let document=try? store.document(at:work.latest)
            return RecoveryIndexView.Item(work:work,name:document?.name ?? "損壞資料",
                detail:(document.map { "\($0.outputWidth) × \($0.outputHeight) px · " } ?? "")+work.latest.lastPathComponent,
                canOpen:document != nil,canOpenPrevious:work.previous.flatMap { try? store.document(at:$0) } != nil)
        }
        recoveryIndex.display(items)
        // One raster at a time; yield between cards and cancel when leaving/reloading.
        recoveryThumbnailTask=Task { @MainActor [weak self] in
            let thumbnailRenderer=MacRenderer()
            for item in items {
                await Task.yield()
                guard !Task.isCancelled, let self else { return }
                var image: NSImage?
                if let data=try? self.store.preview(at:item.work.latest), let cg=try? ImageCodec.decode(data) {
                    image=NSImage(cgImage:cg,size:.zero)
                } else if item.canOpen, let project=try? self.store.load(item.work.latest),
                          let cg=try? thumbnailRenderer.renderCG(project.document,source:project.source,maxDimension:480) {
                    image=NSImage(cgImage:cg,size:.zero)
                }
                self.recoveryIndex.setThumbnail(image,for:item.work.id)
            }
        }
    }
    func openRecoveredWork(_ url: URL, activateWindow: Bool = true) {
        guard !busy else { return }
        perform {
            // Load first: saving the outgoing document can rotate/evict this entry.
            let project=try store.load(url), cg=try ImageCodec.decode(project.source)
            guard cg.width == project.document.sourceWidth, cg.height == project.document.sourceHeight else { throw ModelError.invalidDocument }
            guard try prepareDocumentReplacement("恢復工作") else { return }
            try session.open(project); session.markUnsaved(); projectURL=nil; deletedActiveRecovery=nil
            canvas.selected=nil; canvas.refresh(); showEditorPage(); fitImage(); updateStatus(); _=checkpoint(); if activateWindow { showWindow() }
        }
    }
    func deleteRecoveredWorks(_ ids: [UUID]) {
        guard !busy, !ids.isEmpty else { return }
        perform {
            let owned=Set(try recovery.works().map { $0.id })
            let targets=Set(ids).intersection(owned); guard !targets.isEmpty else { return }
            let alert=NSAlert(); alert.alertStyle = .warning; alert.messageText="永久刪除 \(targets.count) 份恢復工作？"
            alert.informativeText="會刪除所選工作的最新及上一版，無法還原。已另存的 .capto 專案及目前畫布不受影響；目前畫布再次編輯後會建立新的恢復點。"
            alert.addButton(withTitle:"取消").keyEquivalent="\r"
            alert.addButton(withTitle:"永久刪除").keyEquivalent=""
            guard recoveryDeletionConfirmation(alert) == .alertSecondButtonReturn else { return }
            recoveryTimer?.invalidate()
            defer { try? reloadRecoveryIndex() }
            for id in targets {
                try recovery.remove(id:id)
                if id == session.document?.id { deletedActiveRecovery=id; pendingTextRecovery=false }
            }
        }
    }
    @objc func openRecoveryFolder() { perform { try FileManager.default.createDirectory(at:recovery.root,withIntermediateDirectories:true); NSWorkspace.shared.open(recovery.root) } }
    private func checkCapturePermissionOnEntry() {
        if CGPreflightScreenCaptureAccess() { permissionNotice?.close(); permissionNotice=nil; return }
        guard !permissionProbeInFlight, !busy, NSApp.isActive, window?.isVisible == true else { return }
        permissionProbeInFlight=true
        Task { @MainActor in
            defer { permissionProbeInFlight=false }
            do {
                _=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                permissionNotice?.close(); permissionNotice=nil
            } catch {
                guard NSApp.isActive, window?.isVisible == true, !busy else { return }
                let native=error as NSError
                if native.domain == SCStreamErrorDomain && native.code == SCStreamError.Code.userDeclined.rawValue {
                    if Date().timeIntervalSince(lastPermissionNotice) > 30 { showPermissionGuidance() }
                } else { statusLabel.stringValue="無法確認螢幕錄製權限：\(error.localizedDescription)" }
            }
        }
    }
    @objc func showWindow() {
        guard !updateInstallInProgress else { return }
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true); checkCapturePermissionOnEntry()
    }
    @objc func closeWindow() { (NSApp.keyWindow ?? window)?.performClose(nil) }
    @objc func about() { let alert=NSAlert(); alert.messageText="Capto · 本機開發版"; alert.informativeText="原生截圖與標註工具\n圖片與專案只在本機處理。\n支援 macOS 14+ · Apple Silicon"; alert.runModal() }
    private var loginLaunchEnabled: Bool { !UserDefaults.standard.bool(forKey:"disableLoginLaunch") }
    private func configureLoginLaunch() {
        let defaults=UserDefaults.standard
        guard loginLaunchEnabled, !defaults.bool(forKey:"loginLaunchAttempted") else { return }
        // One automatic attempt only. OS removal/approval changes must remain under user control.
        defaults.set(true,forKey:"loginLaunchAttempted")
        if SMAppService.mainApp.status == .notRegistered {
            do { try SMAppService.mainApp.register() } catch { statusLabel.stringValue="登入啟動設定失敗：\(error.localizedDescription)" }
        }
    }
    @objc func toggleLoginLaunch() {
        switch SMAppService.mainApp.status {
        case .enabled:
            do { try SMAppService.mainApp.unregister(); UserDefaults.standard.set(true,forKey:"disableLoginLaunch") } catch { showError(error) }
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
        default:
            do { try SMAppService.mainApp.register(); UserDefaults.standard.set(false,forKey:"disableLoginLaunch"); UserDefaults.standard.set(true,forKey:"loginLaunchAttempted") } catch { showError(error) }
        }
    }
    private func menuConflicts(excludingTools: Bool = false, excludingStop: Bool = false, excludingCapture: Bool = false) -> [HotkeyChoice] {
        func scan(_ menu: NSMenu) -> [HotkeyChoice] {
            menu.items.flatMap { item -> [HotkeyChoice] in
                if let submenu = item.submenu { return scan(submenu) }
                if excludingTools && item.action == #selector(selectToolItem) { return [] }
                if excludingStop && item.action == #selector(stopRecording) { return [] }
                if excludingCapture && item.action == #selector(captureRegion) { return [] }
                guard !item.keyEquivalent.isEmpty else { return [] }
                // Menu comparison uses characters as well as physical-key comparison below.
                let normalized = item.keyEquivalent == "+" ? "=" : item.keyEquivalent.lowercased()
                let key = HotkeyChoice.keyNames.first { $0.value == normalized || HotkeyChoice(key:$0.key,modifiers:0,letter:$0.value).menuKey == item.keyEquivalent }?.key ?? UInt32.max
                var modifiers: UInt32 = item.keyEquivalent == "+" ? UInt32(shiftKey) : 0
                for (flag, carbon) in [(NSEvent.ModifierFlags.command,cmdKey),(.option,optionKey),(.control,controlKey),(.shift,shiftKey)] where item.keyEquivalentModifierMask.contains(flag) { modifiers |= UInt32(carbon) }
                return [.init(key:key,modifiers:modifiers,letter:item.keyEquivalent)]
            }
        }
        return NSApp.mainMenu.map(scan) ?? []
    }
    private func validateMenuConflict(_ choice: HotkeyChoice, excludingTools: Bool = false, excludingStop: Bool = false, excludingCapture: Bool = false) throws {
        if menuConflicts(excludingTools:excludingTools,excludingStop:excludingStop,excludingCapture:excludingCapture).contains(where: { $0.sameChord(as:choice) || ($0.modifiers == choice.modifiers && $0.letter == choice.menuKey.lowercased()) }) {
            throw ServiceError.unavailable("這組快捷鍵與 Capto 選單操作重複。")
        }
    }
    private func validateHotkeyChoice(_ choice: HotkeyChoice) throws {
        try choice.validate()
        try validateMenuConflict(choice,excludingCapture:true)
        if stopShortcut?.sameChord(as:choice) == true || toolShortcuts.values.contains(where: { $0.sameChord(as:choice) }) { throw ServiceError.unavailable("這組快捷鍵與工具或停止錄影重複。") }
    }
    private func refreshShortcutMenus() {
        func update(_ menu: NSMenu) {
            for item in menu.items {
                if item.action == #selector(stopRecording) { item.keyEquivalent=stopShortcut?.menuKey ?? ""; item.keyEquivalentModifierMask=stopShortcut?.flags ?? [] }
                if item.action == #selector(captureRegion) { item.keyEquivalent=captureHotkeyChoice?.menuKey ?? ""; item.keyEquivalentModifierMask=captureHotkeyChoice?.flags ?? [] }
                if let submenu=item.submenu { update(submenu) }
            }
        }
        if let menu=NSApp.mainMenu { update(menu) }; if let menu=statusItem?.menu { update(menu) }
    }
    func applyStopShortcut(_ choice: HotkeyChoice?) throws {
        guard recordingState == .idle else { throw ServiceError.unavailable("請先完成錄影，再修改停止快捷鍵；目前快捷鍵已保留。") }
        if let choice {
            try choice.validateCustom(global:true); try validateMenuConflict(choice,excludingStop:true)
            if captureHotkeyChoice?.sameChord(as:choice) == true || toolShortcuts.values.contains(where: { $0.sameChord(as:choice) }) { throw ServiceError.unavailable("這組快捷鍵與工具或全域速拍重複。") }
            // Probe OS availability before committing the preference. Only the existing screenshot chord is exclusive.
            if choice != .recordingStopDefault {
                try recordingStopHotkey.registerRecordingStop(choice:choice,action:{})
                recordingStopHotkey.unregister()
            }
        }
        try shortcutPreferences.saveRecordingStop(choice); refreshShortcutMenus()
    }
    private func configureSavedHotkey() {
        let defaults=UserDefaults.standard
        let choice: HotkeyChoice
        if defaults.object(forKey:"captureHotkeyKey") != nil {
            choice=HotkeyChoice(key:UInt32(defaults.integer(forKey:"captureHotkeyKey")),modifiers:UInt32(defaults.integer(forKey:"captureHotkeyModifiers")),letter:defaults.string(forKey:"captureHotkeyLetter") ?? "")
        } else {
            let legacy=defaults.integer(forKey:"captureHotkey")
            guard legacy > 0 else { return }
            let names:[UInt32:String]=[UInt32(kVK_ANSI_C):"c",UInt32(kVK_ANSI_S):"s",UInt32(kVK_ANSI_A):"a"]
            let key=UInt32(legacy-1)
            guard let letter=names[key] else { return }
            choice=HotkeyChoice(key:key,modifiers:UInt32(cmdKey|optionKey|controlKey),letter:letter)
        }
        captureHotkeyChoice=choice
        do { try validateHotkeyChoice(choice); try hotkey.register(key:choice.key,modifiers:choice.modifiers) { [weak self] in guard self?.settingsController?.consumeRegisteredShortcut(choice) != true else { return }; self?.beginCapture(.region) }; captureHotkeyRegistered=true; captureHotkeyChoice=choice
            defaults.set(Int(choice.key),forKey:"captureHotkeyKey"); defaults.set(Int(choice.modifiers),forKey:"captureHotkeyModifiers"); defaults.set(choice.letter,forKey:"captureHotkeyLetter")
            defaults.removeObject(forKey:"captureHotkey") }
        catch { statusLabel.stringValue="已儲存快捷鍵無法使用：\(error.localizedDescription)" }
        refreshShortcutMenus()
    }
    @objc func showSettings() { openSettings(.general) }
    @objc func toolKeySettings() { openSettings(.tools) }
    private func openSettings(_ section: SettingsWindowController.Section) {
        if settingsController == nil {
            settingsController=SettingsWindowController(destination:recordingDestination,actions:.init(
                loginEnabled: { SMAppService.mainApp.status == .enabled },
                setLogin: { enabled in
                    if enabled {
                        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
                        if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                    } else if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                        try SMAppService.mainApp.unregister()
                    }
                    UserDefaults.standard.set(!enabled,forKey:"disableLoginLaunch")
                    UserDefaults.standard.set(true,forKey:"loginLaunchAttempted")
                },
                captureChoice: { [weak self] in self?.captureHotkeyChoice },
                setCapture: { [weak self] in try self?.applyCaptureShortcut($0) },
                toolKeys: { [weak self] in self?.toolShortcuts ?? [:] },
                setToolKeys: { [weak self] in try self?.applyToolShortcuts($0) },
                stopChoice: { [weak self] in self?.stopShortcut },
                setStop: { [weak self] in try self?.applyStopShortcut($0) },
                captureStatus: { [weak self] in self?.captureHotkeyChoice != nil && self?.captureHotkeyRegistered != true ? "（尚未成功註冊）" : "" },
                openPermissions: { [weak self] in self?.openPermissions() },
                checkUpdates: { [weak self] in self?.checkForUpdates() },
                continueUpdate: { [weak self] in self?.continueUpdate() }))
        }
        settingsController?.present(section)
    }
    private func applyCaptureShortcut(_ choice: HotkeyChoice?) throws {
        let defaults=UserDefaults.standard
        if let choice {
            try validateHotkeyChoice(choice)
            if choice != captureHotkeyChoice || !captureHotkeyRegistered { try hotkey.register(key:choice.key,modifiers:choice.modifiers) { [weak self] in
                guard self?.settingsController?.consumeRegisteredShortcut(choice) != true else { return }; self?.beginCapture(.region)
            } }
            captureHotkeyRegistered=true
            captureHotkeyChoice=choice
            defaults.set(Int(choice.key),forKey:"captureHotkeyKey")
            defaults.set(Int(choice.modifiers),forKey:"captureHotkeyModifiers")
            defaults.set(choice.letter,forKey:"captureHotkeyLetter")
        } else {
            hotkey.unregister(); captureHotkeyChoice=nil; captureHotkeyRegistered=false
            for key in ["captureHotkeyKey","captureHotkeyModifiers","captureHotkeyLetter","captureHotkey"] { defaults.removeObject(forKey:key) }
        }
        refreshShortcutMenus()
    }
    func applyToolShortcuts(_ values: [Tool:HotkeyChoice]) throws {
        let serialized=Dictionary(uniqueKeysWithValues:values.map { ($0.key.rawValue,$0.value) })
        let conflicts=[captureHotkeyChoice,stopShortcut].compactMap { $0 }
        try ShortcutPreferences.validateTools(serialized,conflicts:conflicts)
        for choice in values.values { try validateMenuConflict(choice,excludingTools:true) }
        try shortcutPreferences.saveTools(serialized)
        toolShortcuts=values
        for tool in Tool.available {
            toolItems[tool]?.keyEquivalent=values[tool]?.menuKey ?? ""
            toolItems[tool]?.keyEquivalentModifierMask=values[tool]?.flags ?? []
        }
        updateToolSidebar()
    }
    func loadFixture() {
        perform {
            let image=try Fixture.make(); try session.open(image,name:"Capto 功能示範")
            try session.edit("示範標註") { doc in
                var arrow=Annotation(tool:.arrow,points:[.init(200,130),.init(470,320)]); arrow.style.width=9
                var text=Annotation(tool:.text,points:[.init(140,60)]); text.text="把重點說清楚。"; text.style.fontSize=38
                var box=Annotation(tool:.roundedRectangle,points:[.init(455,295),.init(760,420)]); box.style.width=5
                doc.objects=[arrow,text,box]
            }; canvas.refresh(); fitImage(); updateStatus()
        }
    }
}
private extension NSBox { static func separator() -> NSBox { let box=NSBox(); box.boxType = .separator; return box } }
