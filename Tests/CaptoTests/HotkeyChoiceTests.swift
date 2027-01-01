import Testing
import Carbon
import MacPlatform

struct HotkeyChoiceTests {
    @Test func acceptsEditableGlobalChordAndRejectsInternalToolCollision() throws {
        let choice=HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:UInt32(cmdKey|optionKey),letter:"a")
        try choice.validate(toolLetters:["b"])
        #expect(choice.display == "⌥⌘A")
        #expect(throws: Error.self) { try choice.validate(toolLetters:["a"]) }
    }
    @Test func symbolicFixtureIncludesOnlyEnabledExactChord() {
        let choice=HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:UInt32(cmdKey|optionKey|controlKey),letter:"a")
        let key:[String:Any]=["kHISymbolicHotKeyCode":NSNumber(value:kVK_ANSI_A),"kHISymbolicHotKeyModifiers":NSNumber(value:cmdKey|optionKey|controlKey),"kHISymbolicHotKeyEnabled":true]
        #expect(choice.conflictsWithSymbolicHotkeys([key]))
        var disabled=key; disabled["kHISymbolicHotKeyEnabled"]=false
        #expect(!choice.conflictsWithSymbolicHotkeys([disabled]))
        var different=key; different["kHISymbolicHotKeyModifiers"]=NSNumber(value:cmdKey|optionKey)
        #expect(!choice.conflictsWithSymbolicHotkeys([different]))
        #expect(!choice.conflictsWithSymbolicHotkeys([[:]]))
    }
    @Test func rejectsSymbolicAndBareEditingKeys() throws {
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_F1),modifiers:UInt32(cmdKey|optionKey),letter:"").validate() }
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_ANSI_C),modifiers:UInt32(cmdKey),letter:"c").validate() }
        try HotkeyChoice(key:UInt32(kVK_ANSI_C),modifiers:UInt32(cmdKey|optionKey|controlKey),letter:"c").validate()
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_ANSI_Q),modifiers:UInt32(cmdKey|controlKey),letter:"q").validate() }
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_ANSI_A),modifiers:UInt32(cmdKey|shiftKey),letter:"b").validate() }
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_ANSI_S),modifiers:UInt32(cmdKey|shiftKey),letter:"s").validate() }
        #expect(throws: Error.self) { try HotkeyChoice(key:UInt32(kVK_ANSI_D),modifiers:UInt32(cmdKey|optionKey),letter:"d").validate() }
    }
}
