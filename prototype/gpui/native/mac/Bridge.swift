import AppKit
import EditorCore
import ServiceManagement
import Carbon
import UniformTypeIdentifiers
#if CAPTO_INSTALLED
import Sparkle
private let name = MacText.appName
private let badge = MacText.appName
#else
private let name = MacText.labName
private let badge = MacText.labBadge
#endif
import MacPlatform
import PlatformContracts
import ScreenCaptureKit

// GPUI owns the AppKit run loop. Never call back into a borrowed GPUI window.
// The C receiver copies these bytes to its channel before returning.
public typealias Sink = @convention(c) (UnsafePointer<CChar>, UnsafeRawPointer?, Int) -> Void
private struct Command: Decodable {
    struct Export: Codable {
        let jpeg: Bool
        var quality: Double
        var background: [Double]
        var path: String?
    }
    let export: Export?
    let action: String
    let chinese: Bool?
    let audio: Bool
    let shadows: Bool
    let directory: String?
    let captureKey: String
    let stopKey: String
    let hideShortcuts: Bool?
    let showMenuBar: Bool?
}
// GPUI registers a cursor rect covering the whole window. Set the drawing
// cursor after dispatch instead of competing with that rect in a sibling view.
@MainActor private final class Bridge: NSObject {
    private var arrowBounds = NSRect.zero
    private var arrowInk: UInt32?
    private var arrowPointer: NSCursor?
    private var cursorMonitor: Any?
    private var cursorPending = false
    private var showingArrow = false

    private func trackCursor() {
        cursorMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate,
            .leftMouseDragged, .leftMouseDown, .leftMouseUp, .scrollWheel
        ]) { [weak self] event in
            if let self, !self.arrowBounds.isEmpty || self.showingArrow {
                self.scheduleCursor()
            }
            return event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleCursor),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleCursor),
                                               name: NSWindow.didResignKeyNotification, object: nil)
    }

    @objc private func scheduleCursor() {
        guard !cursorPending else { return }
        cursorPending = true
        DispatchQueue.main.async { [weak self] in
            self?.cursorPending = false
            self?.applyCursor()
        }
    }

    private func applyCursor() {
        guard let window = editor, window.isKeyWindow, window.isVisible,
              window.attachedSheet == nil, let content = window.contentView,
              !arrowBounds.isEmpty, let arrowPointer else {
            restoreCursor()
            return
        }
        let point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let y = content.isFlipped ? point.y : content.bounds.height - point.y
        guard arrowBounds.contains(NSPoint(x: point.x, y: y)),
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber else {
            restoreCursor()
            return
        }
        if NSCursor.current !== arrowPointer { arrowPointer.set() }
        showingArrow = true
    }

    private var restoreKind: UInt32 = 0

    private func restoreCursor() {
        if showingArrow, NSCursor.current === arrowPointer {
            switch restoreKind {
            case 1: NSCursor.openHand.set()
            case 2: NSCursor.pointingHand.set()
            case 3: NSCursor.closedHand.set()
            default: NSCursor.arrow.set()
            }
        }
        showingArrow = false
    }

    func setArrow(_ rect: NSRect, _ color: UInt32) {
        if rect.isEmpty {
            restoreKind = color
            guard !arrowBounds.isEmpty || showingArrow else { return }
            arrowBounds = rect
            applyCursor()
            return
        }
        guard arrowBounds != rect || arrowInk != color else { return }
        arrowBounds = rect
        restoreKind = 0
        if arrowInk != color {
            arrowInk = color
            let rgb = Color(Double(color >> 16 & 255)/255, Double(color >> 8 & 255)/255, Double(color & 255)/255)
            arrowPointer = ToolCursor.make(tool: .arrow, color: rgb, stamp: "")
        }
        applyCursor()
    }
    static let shared = Bridge()
    var sink: Sink?
    private weak var initialWindow: NSWindow?
    private var editor: NSWindow? {
        initialWindow ?? NSApp.windows.first { $0.title.hasPrefix(name) } ?? NSApp.mainWindow
    }
    let capture = MacCapture()
    let recorder = MacScreenRecording()
    var keys: [String:MacHotkey] = [:]
    var item: NSStatusItem?
    var hideShortcuts = false
    var menuKeys: [String:String] = [:]
    var working = false
    var recording = false
    var finalizing = false
    var sound: NSSound?
    #if CAPTO_INSTALLED
    lazy var updater = SPUStandardUpdaterController(updaterDelegate:self, userDriverDelegate:nil)
    var pending: (() -> Void)?
    var applying = false
    #endif
    func send(_ kind: String, _ data: Data = Data()) {
        kind.withCString { k in data.withUnsafeBytes { buf in sink?(k, buf.baseAddress, buf.count) } }
    }
    func text(_ kind: String, _ message: String) { send(kind, Data(message.utf8)) }
    func install(_ handler: @escaping Sink) {
        sink = handler
        initialWindow = editor
        trackCursor()
        installMenus()
        #if CAPTO_INSTALLED
        if let brush = UserDefaults.standard.data(forKey:"style") { send("legacyBrush",brush) }
        if let colors = UserDefaults.standard.data(forKey:"recentAnnotationColors") { send("legacyColors",colors) }
        _ = updater
        #endif
        if let path = Bundle.main.path(forResource:"Capture", ofType:"wav") {
            sound = NSSound(contentsOfFile:path, byReference:false)
        }
        recorder.onFailure = { [weak self] error in
            self?.recording = false
            self?.menu()
            self?.failure(error)
        }
        // GPUI has no pre-termination callback on macOS. Veto Dock Quit during recording.
        if let cls = NSApp.delegate.map({ type(of:$0) as AnyClass }) {
            let veto: @convention(block) (AnyObject, NSApplication) -> UInt = { _, _ in
                let b = Bridge.shared
                if b.recording || b.finalizing || b.working {
                    b.show()
                    b.send("blocked")
                    return NSApplication.TerminateReply.terminateCancel.rawValue
                }
                return NSApplication.TerminateReply.terminateNow.rawValue
            }
            class_addMethod(cls, NSSelectorFromString("applicationShouldTerminate:"), imp_implementationWithBlock(veto), "Q@:@")
        }
        menu()
        let info=Bundle.main.infoDictionary
        let version=info?["CFBundleShortVersionString"] as? String ?? name
        let build=info?["CFBundleVersion"] as? String ?? "–"
        text("version", "\(version) (\(build))")
        text("ready", capture.permission == .granted ? "granted" : "needsPermission")
    }
    private var installedItems = [NSMenuItem]()
    private func installMenus() {
        for item in installedItems { item.menu?.removeItem(item) }
        installedItems.removeAll()
        let bar = NSApp.mainMenu ?? NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            installedItems.append(item)
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: String, _ key: String = "",
                 _ flags: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: key)
            installedItems.append(item)
            item.keyEquivalentModifierMask = flags
            item.representedObject = action
            item.target = self
        }
        let app = bar.items.first?.submenu ?? submenu(name)
        #if CAPTO_INSTALLED
        add(app, MacText.choose("About Capto","關於 Capto"), "about")
        add(app, MacText.appSettings, "settings", ",")
        add(app, MacText.checkUpdates, "updates")
        let divider = NSMenuItem.separator()
        installedItems.append(divider)
        app.addItem(divider)
        #endif
        if !app.items.contains(where: { $0.keyEquivalent == "q" }) {
            add(app, String(format: MacText.quitApp, name), "quit", "q")
        }
        let file = submenu(MacText.fileMenu)
        add(file, MacText.openFile, "open", "o")
        add(file, MacText.saveAs, "save", "s", [.command, .shift])
        add(file, MacText.exportImage, "export", "e")
        file.addItem(.separator())
        add(file, MacText.historyMenu, "history")
        add(file, MacText.revealRecovery, "recovery")
        add(file, MacText.closeEditor, "close", "w")
        let editMenu = submenu(MacText.editMenu)
        add(editMenu, MacText.undoEdit, "undo")
        add(editMenu, MacText.redoEdit, "redo")
        add(editMenu, MacText.copyResult, "copyResult")
        add(editMenu, MacText.pasteBase, "pasteBase")
        add(editMenu, MacText.duplicateObject, "duplicateObject")
        add(editMenu, MacText.deleteObject, "deleteObject")
        add(editMenu, MacText.frontObject, "frontObject")
        add(editMenu, MacText.backObject, "backObject")
        let toolsMenu = submenu(MacText.toolsMenu)
        for tool in Tool.available { add(toolsMenu, tool.interfaceTitle, "tool:" + tool.rawValue) }
        #if CAPTO_INSTALLED
        add(toolsMenu, MacText.toolSettings, "toolSettings")
        publishTools()
        #endif
        toolsMenu.addItem(.separator())
        add(toolsMenu, MacText.applyCrop, "applyCrop")
        add(toolsMenu, MacText.resizeImage, "resizeImage")
        add(toolsMenu, MacText.rotateRight, "rotateRight")
        add(toolsMenu, MacText.rotateLeft, "rotateLeft")
        add(toolsMenu, MacText.rotateHalf, "rotateHalf")
        let capture = submenu(MacText.captureMenu)
        add(capture, MacText.record, "record")
        add(capture, MacText.stop, "stop")
        add(capture, MacText.revealMovie, "reveal")
        capture.addItem(.separator())
        add(capture, MacText.copyRegion, "region")
        add(capture, MacText.regionEditor, "regionEditor")
        add(capture, MacText.displayEditor, "displayEditor", "2", [.command, .control])
        add(capture, MacText.windowEditor, "windowEditor", "3", [.command, .control])
        add(capture, MacText.captureSettings, "captureSettings")
        let view = submenu(MacText.viewMenu)
        add(view, MacText.zoomIn, "plus", "+")
        add(view, MacText.zoomOut, "minus", "-")
        add(view, MacText.actualSize, "actual", "0")
        add(view, MacText.fitImage, "fit", "9")
        NSApp.mainMenu = bar
    }
    #if CAPTO_INSTALLED
    private var preferences: SettingsWindowController?
    private let shortcuts = ShortcutPreferences()
    private func publishTools() {
        if let data = try? JSONEncoder().encode(shortcuts.tools.mapValues { $0.display }) {
            send("toolKeys", data)
        }
    }
    private func openSettings(_ section: SettingsWindowController.Section) {
        if preferences == nil {
            let actions = SettingsWindowController.Actions(
                loginEnabled: { SMAppService.mainApp.status == .enabled },
                setLogin: { enabled in
                    let app = SMAppService.mainApp
                    if enabled && app.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
                    if enabled && app.status != .enabled { try app.register() }
                    if !enabled && (app.status == .enabled || app.status == .requiresApproval) { try app.unregister() }
                    UserDefaults.standard.set(!enabled, forKey:"disableLoginLaunch")
                    UserDefaults.standard.set(true, forKey:"loginLaunchAttempted")
                },
                captureChoice: { nil }, setCapture: { _ in },
                toolKeys: { [unowned self] in
                    let saved = shortcuts.tools
                    return Dictionary(uniqueKeysWithValues: Tool.available.compactMap { tool in
                        saved[tool.rawValue].map { (tool, $0) }
                    })
                },
                setToolKeys: { [unowned self] choices in
                    let map = Dictionary(uniqueKeysWithValues: choices.map { ($0.key.rawValue, $0.value) })
                    try ShortcutPreferences.validateTools(map, conflicts: [])
                    for key in map.values {
                        let flags = key.flags
                        if (flags == .command && "acvdszeonqwyx,=+-019".contains(key.letter))
                            || (flags == [.command,.shift] && "scvz=".contains(key.letter))
                            || (flags == [.command,.control] && ["2","3"].contains(key.letter))
                            || (flags == [.control,.option,.shift] && keys[key.letter.uppercased()] != nil) {
                            throw ServiceError.unavailable(MacText.keyConflict)
                        }
                    }
                    try shortcuts.saveTools(map)
                    publishTools()
                },
                stopChoice: { nil }, setStop: { _ in },
                openPermissions: { [unowned self] in text("request","privacy") },
                checkUpdates: { [unowned self] in updater.checkForUpdates(nil) },
                continueUpdate: { [unowned self] in if pending != nil { send("prepareUpdate") } })
            preferences = SettingsWindowController(destination: RecordingDestination(), actions: actions,
                                                   sections: [.general,.tools,.updates])
        }
        preferences?.present(section)
    }
    #endif
    private func exportImage(_ options: Command.Export?, directory: String?) {
        guard var options, options.background.count == 3, let window = editor,
              window.attachedSheet == nil else { send("exportFailed"); return }
        let panel = NSSavePanel()
        if let directory {
            panel.directoryURL = URL(fileURLWithPath:directory,isDirectory:true)
        }
        panel.allowedContentTypes = [options.jpeg ? .jpeg : .png]
        panel.nameFieldStringValue = ImageExportFilename.make(format: options.jpeg ? .jpeg : .png)
        let quality = NSSlider(value: options.quality, minValue: 0.01, maxValue: 1, target: nil, action: nil)
        let color = NSColorWell()
        if options.jpeg {
            let rgb = options.background
            color.color = NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
            quality.setAccessibilityLabel(MacText.qualityLabel)
            color.setAccessibilityLabel(MacText.backgroundLabel)
            let row = NSStackView(views: [NSTextField(labelWithString: MacText.qualityLabel), quality,
                                          NSTextField(labelWithString: MacText.backgroundLabel), color])
            row.frame = NSRect(x: 0, y: 0, width: 420, height: 36)
            panel.accessoryView = row
        }
        working = true
        panel.beginSheetModal(for: window) { [self] result in
            working = false
            if color.isActive { color.deactivate(); NSColorPanel.shared.orderOut(nil) }
            guard result == .OK, let url = panel.url else { send("exportCancel"); return }
            options.path = url.path
            if options.jpeg, let rgb = color.color.usingColorSpace(.sRGB) {
                options.quality = quality.doubleValue
                options.background = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            }
            guard let data = try? JSONEncoder().encode(options) else { send("exportFailed"); return }
            send("exportReady", data)
        }
    }
    private func setMenuBarVisible(_ visible: Bool) {
        if visible && item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item?.button?.toolTip = name
        } else if !visible, let current = item {
            NSStatusBar.system.removeStatusItem(current)
            item = nil
        }
    }
    func menu() {
        guard let item else { return }
        let m = NSMenu()
        item.button?.title = finalizing ? badge + " …" : recording ? "🔴 " + badge : badge
        func add(_ label:String, _ action:String) {
            let shortcut = hideShortcuts ? nil : (action == "quit" ? MacText.quitKey : menuKeys[action])
            let title = label + (shortcut.map { "    " + $0 } ?? "")
            let entry = m.addItem(withTitle:title, action:#selector(invoke(_:)), keyEquivalent:"")
            entry.representedObject = action
            entry.target = self
        }
        add(String(format:MacText.openApp,name),"show")
        if recording && !finalizing { add(MacText.stop,"stop") }
        else if !working && !finalizing {
            add(MacText.copyRegion,"region")
            add(MacText.regionEditor,"regionEditor")
            add(MacText.copyDisplay,"display")
            add(MacText.copyWindow,"window")
            add(MacText.record,"record")
        }
        m.addItem(.separator())
        #if CAPTO_INSTALLED
        add(MacText.appSettings, "settings")
        add(pending == nil ? MacText.checkUpdates : MacText.resumeUpdate, "updates")
        #endif
        add(String(format:MacText.quitApp,name),"quit")
        item.menu = m
    }
    @objc func invoke(_ sender:NSMenuItem) {
        #if CAPTO_INSTALLED
        if (sender.representedObject as? String) == "toolSettings" {
            openSettings(.tools)
            return
        }
        if (sender.representedObject as? String) == "updates" {
            if pending != nil { send("prepareUpdate") }
            else { updater.updater.checkForUpdates() }
            return
        }
        #endif
        guard let action = sender.representedObject as? String else { return }
        if action == "close" { NSApp.keyWindow?.performClose(nil); return }
        if sender.menu !== item?.menu && action != "quit" && editor?.isKeyWindow != true { return }
        if action.hasPrefix("tool:") { text("tool",String(action.dropFirst(5))); return }
        if ["settings","captureSettings","about"].contains(action) { show() }
        text("request",action)
    }
    func show() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps:true)
        editor?.deminiaturize(nil)
        editor?.makeKeyAndOrderFront(nil)
    }
    func register(_ cmd:Command) throws {
        let codes:[UInt32] = [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
        let flags = UInt32(controlKey | optionKey | shiftKey)
        let requested = [cmd.captureKey,cmd.stopKey].filter { !$0.isEmpty }
        var staged = [String:MacHotkey]()
        do {
            for letter in requested where keys[letter] == nil {
                guard letter.utf8.count == 1, let key = letter.utf8.first, (65...90).contains(key) else {
                    throw ServiceError.unavailable(MacText.letterOnly)
                }
                let hotkey = MacHotkey()
                try hotkey.register(key:codes[Int(key-65)],modifiers:flags) { [weak self] in
                    self?.text("hotkey",letter)
                }
                staged[letter] = hotkey
            }
        } catch { staged.values.forEach { $0.unregister() }; throw error }
        for key in Array(keys.keys) where !requested.contains(key) { keys.removeValue(forKey:key)?.unregister() }
        keys.merge(staged) { old,_ in old }
        menuKeys.removeAll()
        if !cmd.captureKey.isEmpty { menuKeys["region"] = MacText.globalKeys + cmd.captureKey }
        if !cmd.stopKey.isEmpty { menuKeys["stop"] = MacText.globalKeys + cmd.stopKey }
        menu()
    }
    func failure(_ error:Error) {
        switch error {
        case ServiceError.cancelled: send("cancel")
        case ServiceError.permissionDenied: send("denied")
        default: text("error",error.localizedDescription)
        }
    }
    func run(_ cmd: Command) async {
        switch cmd.action {
        #if CAPTO_INSTALLED
        case "macOptions": openSettings(.general)
        case "toolOptions": openSettings(.tools)
        case "updates":
            if pending != nil { send("prepareUpdate") }
            else { updater.updater.checkForUpdates() }
        case "installUpdate":
            guard !working, !recording, !finalizing, let resume = pending else {
                send("updateAborted")
                return
            }
            applying = true
            pending = nil
            menu()
            DispatchQueue.main.async { resume() }
        #endif
        case "language":
            let english = cmd.chinese != true
            if MacText.english != english {
                MacText.english = english
                #if CAPTO_INSTALLED
                preferences?.close()
                preferences = nil
                #endif
                installMenus()
                menu()
            }
        case "export": exportImage(cmd.export, directory: cmd.directory)
        case "hints":
            hideShortcuts = cmd.hideShortcuts ?? false
            capture.hideShortcuts = hideShortcuts
            setMenuBarVisible(cmd.showMenuBar ?? false)
            menu()
        case "keys":
            do { try register(cmd); send("keys") } catch { text("conflict",error.localizedDescription) }
        case "hide":
            if let window = editor {
                window.orderOut(nil)
                if !window.isVisible { send("hidden") }
            } else { NSApp.hide(nil) }
        case "show": show()
        case "sound": sound?.play()
        case "privacy":
            if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
        case "stop":
            guard recording, !finalizing else { return }
            finalizing = true
            menu()
            defer { finalizing = false; recording = false; menu() }
            do { let file = try await recorder.stop(); text("saved", file.path) }
            catch { failure(error) }
        case "record","region","display","window":
            guard !working, !recording, !finalizing else { return }
            working = true
            menu()
            defer { working = false; menu() }
            do {
                if cmd.action == "record" {
                    let region = try await capture.selectRecordingRegion()
                    let directory = cmd.directory.map { URL(fileURLWithPath:$0,isDirectory:true) }
                    try await recorder.start(region:region,options:.init(systemAudio:cmd.audio,outputDirectory:directory))
                    recording = true
                    send("started")
                } else if let mode = CaptureMode(rawValue:cmd.action) {
                    let image = try await capture.capture(CaptureRequest(mode,shadows:cmd.shadows))
                    send("png",image.data)
                }
            } catch { failure(error) }
        default: text("error",MacText.unsupported)
        }
    }
}

@_cdecl("lab_arrow_cursor") public func arrowCursor(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: UInt32) {
    // Finish GPUI painting and cursor updates before accessing the window.
    DispatchQueue.main.async {
        Bridge.shared.setArrow(NSRect(x: x, y: y, width: width, height: height), color)
    }
}

@_cdecl("lab_install") public func install(_ handler: @escaping Sink) {
    MainActor.assumeIsolated { Bridge.shared.install(handler) }
}
@_cdecl("lab_command") public func command(_ data:UnsafeRawPointer, _ length:Int) {
    let bytes = Data(bytes:data,count:length)
    Task { @MainActor in
        do { try await Bridge.shared.run(JSONDecoder().decode(Command.self,from:bytes)) }
        catch { Bridge.shared.failure(error) }
    }
}

#if CAPTO_INSTALLED
extension Bridge: SPUUpdaterDelegate {
    @objc(updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:)
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock handler: @escaping () -> Void) -> Bool {
        pending = handler
        menu()
        send("prepareUpdate")
        return true
    }
    @objc(updater:didAbortWithError:)
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        pending = nil
        menu()
        if applying { applying = false; send("updateAborted") }
    }
}
#endif
