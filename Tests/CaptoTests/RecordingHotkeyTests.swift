import Testing
import Carbon
@testable import MacPlatform

@MainActor struct RecordingHotkeyTests {
    @Test func separateRegistrationsRouteOnlyMatchingEventsAndIgnoreStaleIDs() throws {
        let first=MacHotkey(),second=MacHotkey()
        defer { first.unregister(); second.unregister() }
        var captures=0,stops=0
        let modifiers=UInt32(cmdKey|shiftKey|controlKey|optionKey)
        try first.register(key:UInt32(kVK_F18),modifiers:modifiers) { captures += 1 }
        try second.register(key:UInt32(kVK_F19),modifiers:modifiers) { stops += 1 }
        let captureID=try #require(first.activeID),stopID=try #require(second.activeID)
        #expect(captureID != stopID)
        #expect(try send(id:captureID) == noErr)
        #expect(captures == 1); #expect(stops == 0)
        #expect(try send(id:stopID) == noErr)
        #expect(captures == 1); #expect(stops == 1)
        try first.register(key:UInt32(kVK_F17),modifiers:modifiers) { captures += 1 }
        #expect(try send(id:captureID) == eventNotHandledErr)
        #expect(try send(id:try #require(first.activeID)) == noErr)
        second.unregister()
        #expect(try send(id:stopID) == eventNotHandledErr)
        #expect(captures == 2); #expect(stops == 1)
    }
    private func send(id: UInt32) throws -> OSStatus {
        var event: EventRef?
        #expect(CreateEvent(nil,OSType(kEventClassKeyboard),UInt32(kEventHotKeyPressed),0,OptionBits(kEventAttributeUserEvent),&event) == noErr)
        let value=try #require(event); defer { ReleaseEvent(value) }
        var keyID=EventHotKeyID(signature:0x4350544F,id:id)
        #expect(SetEventParameter(value,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),MemoryLayout<EventHotKeyID>.size,&keyID) == noErr)
        return SendEventToEventTarget(value,GetApplicationEventTarget())
    }
}
