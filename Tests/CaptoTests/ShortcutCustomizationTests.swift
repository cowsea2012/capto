import Testing
import AppKit
import Carbon
import EditorCore
import PlatformContracts
import MacPlatform
@testable import Capto

struct ShortcutPreferencesTests {
    private func isolated() throws -> (UserDefaults, String) {
        let name="Capto.ShortcutTests.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName:name)),name)
    }
    @Test func newInstallHasNoToolDefaultsAndLegacyOnlyMigratesExplicitOverrides() throws {
        let (defaults,name)=try isolated(); defer { defaults.removePersistentDomain(forName:name) }
        let preferences=ShortcutPreferences(defaults:defaults)
        #expect(preferences.tools.isEmpty)
        defaults.set(["arrow":"a","text":"","pen":"m"],forKey:"toolKeys")
        #expect(Set(preferences.tools.keys) == ["arrow","pen"])
        #expect(preferences.tools["arrow"]?.display == "⌥⌘A")
        try preferences.saveTools([:])
        #expect(ShortcutPreferences(defaults:defaults).tools.isEmpty)
        #expect(defaults.object(forKey:"toolKeys") == nil)
    }
    @Test func completeChordsAndStopDisableSurviveReload() throws {
        let (defaults,name)=try isolated(); defer { defaults.removePersistentDomain(forName:name) }
        let preferences=ShortcutPreferences(defaults:defaults)
        let function=HotkeyChoice(key:UInt32(kVK_F12),modifiers:UInt32(controlKey | shiftKey),letter:"f12")
        let punctuation=HotkeyChoice(key:UInt32(kVK_ANSI_Period),modifiers:UInt32(optionKey),letter:".")
        try preferences.saveTools(["arrow":function,"text":punctuation])
        #expect(ShortcutPreferences(defaults:defaults).tools["arrow"] == function)
        #expect(function.display == "⌃⇧F12"); #expect(function.menuKey.unicodeScalars.first?.value == 0xF70F)
        #expect(punctuation.display == "⌥.")
        #expect(HotkeyChoice.keyNames[UInt32(kVK_ANSI_Period)] == ".")
        #expect(HotkeyChoice.keyNames[UInt32(kVK_ANSI_Grave)] == "`")
        try preferences.saveRecordingStop(function)
        #expect(ShortcutPreferences(defaults:defaults).recordingStop == function)
        try preferences.saveRecordingStop(nil)
        #expect(ShortcutPreferences(defaults:defaults).recordingStop == nil)
    }
    @Test func duplicateGlobalConflictsAndEditingNavigationAreRejected() throws {
        let bare=HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:0,letter:"a")
        try bare.validateCustom()
        #expect(throws:Error.self) { try bare.validateCustom(global:true) }
        #expect(throws:Error.self) { try ShortcutPreferences.validateTools(["arrow":bare,"text":bare],conflicts:[]) }
        #expect(throws:Error.self) { try ShortcutPreferences.validateTools(["arrow":bare],conflicts:[bare]) }
        for key in [kVK_LeftArrow,kVK_Delete,kVK_Return,kVK_Tab,kVK_Escape,kVK_Space] {
            #expect(throws:Error.self) { try HotkeyChoice(key:UInt32(key),modifiers:0,letter:"").validateCustom() }
        }
    }
}

@MainActor struct ShortcutCustomizationTests {
    private func event(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "a") throws -> NSEvent {
        try #require(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code))
    }
    @Test func recorderButtonActionArmsAndFocusesRecorder() {
        _=NSApplication.shared
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:100),styleMask:.titled,backing:.buffered,defer:false)
        let field=ShortcutRecorder(frame:NSRect(x:20,y:20,width:300,height:32))
        window.contentView?.addSubview(field)
        #expect(!field.isArmed)
        field.performClick(nil)
        #expect(field.isArmed)
        #expect(window.firstResponder === field)
        window.orderOut(nil)
    }
    @Test func recorderRequiresArmingCancelsEscapeAndTabAndPreservesChoiceOnInvalidInput() throws {
        let field=ShortcutRecorder(frame:.zero)
        let original=HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:UInt32(cmdKey|optionKey),letter:"a")
        field.setSaved(original)
        #expect(!field.consume(try event(UInt16(kVK_ANSI_B),text:"b"))); #expect(field.choice == original)
        field.arm(); #expect(field.consume(try event(UInt16(kVK_Escape)))); #expect(field.choice == original); #expect(!field.isArmed)
        field.arm(); #expect(!field.consume(try event(UInt16(kVK_Tab)))); #expect(field.choice == original)
        field.arm(); #expect(field.consume(try event(UInt16(kVK_Delete)))); #expect(field.invalidAttempt); #expect(field.choice == original)
        #expect(field.consume(try event(UInt16(kVK_ANSI_7),flags:[.control,.shift],text:"&")))
        #expect(field.choice?.display == "⌃⇧7"); #expect(!field.isArmed); #expect(!field.invalidAttempt)
    }
    @Test func applyingDuplicateOrMenuConflictNeverPartiallyChangesSavedOrActiveTools() throws {
        _=NSApplication.shared
        let name="Capto.ShortcutController.\(UUID().uuidString)"
        let defaults=try #require(UserDefaults(suiteName:name)); defer { defaults.removePersistentDomain(forName:name) }
        let controller=AppController(); controller.shortcutPreferences=ShortcutPreferences(defaults:defaults)
        let arrow=NSMenuItem(title:"箭頭",action:nil,keyEquivalent:"")
        let text=NSMenuItem(title:"文字",action:nil,keyEquivalent:"")
        controller.toolItems=[.arrow:arrow,.text:text]
        let original=HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:0,letter:"a")
        try controller.applyToolShortcuts([.arrow:original])
        #expect(throws:Error.self) { try controller.applyToolShortcuts([.arrow:original,.text:original]) }
        #expect(arrow.keyEquivalent == "a"); #expect(text.keyEquivalent.isEmpty)
        #expect(controller.shortcutPreferences.tools == ["arrow":original])
        let oldMenu=NSApp.mainMenu; defer { NSApp.mainMenu=oldMenu }
        let menu=NSMenu(); let item=NSMenuItem(title:"儲存",action:nil,keyEquivalent:"s"); item.keyEquivalentModifierMask = .command; menu.addItem(item); NSApp.mainMenu=menu
        let conflict=HotkeyChoice(key:UInt32(kVK_ANSI_S),modifiers:UInt32(cmdKey),letter:"s")
        #expect(throws:Error.self) { try controller.applyToolShortcuts([.text:conflict]) }
        #expect(controller.shortcutPreferences.tools == ["arrow":original]); #expect(arrow.keyEquivalent == "a")
        try controller.applyToolShortcuts([:]); #expect(arrow.keyEquivalent.isEmpty)
        #expect(ShortcutPreferences(defaults:defaults).tools.isEmpty)
    }
    @Test func stopChangesDuringSelectionKeepSavedPreference() async throws {
        _=NSApplication.shared
        let name="Capto.StopShortcut.\(UUID().uuidString)"
        let defaults=try #require(UserDefaults(suiteName:name)); defer { defaults.removePersistentDomain(forName:name) }
        let controller=AppController(); controller.shortcutPreferences=ShortcutPreferences(defaults:defaults)
        controller.recordingRegionSelector = { throw ServiceError.cancelled }
        controller.startRecording()
        #expect(controller.recordingState == .selecting)
        #expect(throws:Error.self) { try controller.applyStopShortcut(nil) }
        #expect(controller.shortcutPreferences.recordingStop == .recordingStopDefault)
        for _ in 0..<20 where controller.recordingState != .idle { await Task.yield() }
        #expect(controller.recordingState == .idle)
    }
    @Test func toolMenuDoesNotConsumeTextEditingOrOtherWindows() {
        _=NSApplication.shared
        let controller=AppController(), window=NSWindow(contentRect:NSRect(x:0,y:0,width:200,height:100),styleMask:.titled,backing:.buffered,defer:false)
        controller.window=window
        let editor=NSTextView(frame:window.contentView!.bounds); window.contentView?.addSubview(editor)
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(editor)
        defer { window.orderOut(nil) }
        let item=NSMenuItem(title:"箭頭",action:#selector(AppController.selectToolItem(_:)),keyEquivalent:"a")
        #expect(!controller.validateMenuItem(item))
    }
}
