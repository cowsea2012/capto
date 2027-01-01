import AppKit
import Carbon
import PlatformContracts

public struct HotkeyChoice: Equatable, Hashable, Codable {
    public let key: UInt32
    public let modifiers: UInt32
    public let letter: String
    public init(key: UInt32, modifiers: UInt32, letter: String) {
        self.key=key; self.modifiers=modifiers; self.letter=letter.lowercased()
    }
    public var display: String {
        let parts=[(controlKey,"⌃"),(optionKey,"⌥"),(shiftKey,"⇧"),(cmdKey,"⌘")]
        return parts.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined()+letter.uppercased()
    }
    public func conflictsWithSymbolicHotkeys(_ entries: [[String:Any]]) -> Bool {
        entries.contains { entry in
            guard let enabled=entry["kHISymbolicHotKeyEnabled"] as? Bool, enabled,
                  let code=entry["kHISymbolicHotKeyCode"] as? NSNumber,
                  let flags=entry["kHISymbolicHotKeyModifiers"] as? NSNumber else { return false }
            return code.uint32Value == key && flags.uint32Value == modifiers
        }
    }
    public func validate(toolLetters: Set<String> = []) throws {
        let allowed=UInt32(controlKey|optionKey|shiftKey|cmdKey)
        let letters:[UInt32:String]=[
            UInt32(kVK_ANSI_A):"a",UInt32(kVK_ANSI_B):"b",UInt32(kVK_ANSI_C):"c",UInt32(kVK_ANSI_D):"d",UInt32(kVK_ANSI_E):"e",UInt32(kVK_ANSI_F):"f",UInt32(kVK_ANSI_G):"g",UInt32(kVK_ANSI_H):"h",UInt32(kVK_ANSI_I):"i",UInt32(kVK_ANSI_J):"j",UInt32(kVK_ANSI_K):"k",UInt32(kVK_ANSI_L):"l",UInt32(kVK_ANSI_M):"m",UInt32(kVK_ANSI_N):"n",UInt32(kVK_ANSI_O):"o",UInt32(kVK_ANSI_P):"p",UInt32(kVK_ANSI_Q):"q",UInt32(kVK_ANSI_R):"r",UInt32(kVK_ANSI_S):"s",UInt32(kVK_ANSI_T):"t",UInt32(kVK_ANSI_U):"u",UInt32(kVK_ANSI_V):"v",UInt32(kVK_ANSI_W):"w",UInt32(kVK_ANSI_X):"x",UInt32(kVK_ANSI_Y):"y",UInt32(kVK_ANSI_Z):"z"
        ]
        guard modifiers & ~allowed == 0,
              modifiers.nonzeroBitCount >= 2,
              letter.count == 1,
              letter.utf8.allSatisfy({ (97...122).contains($0) }),
              letters[key] == letter else {
            throw ServiceError.unavailable(MacText.keyModifiers)
        }
        // macOS symbolic keys and common app editing are deliberately excluded.
        let systemReserved = (modifiers == UInt32(cmdKey|shiftKey) && "qszcv".contains(letter)) || (modifiers == UInt32(cmdKey|controlKey) && letter == "q") || (modifiers == UInt32(cmdKey|optionKey) && "dhm".contains(letter))
        if systemReserved {
            throw ServiceError.unavailable(MacText.reservedKey)
        }
        if modifiers == UInt32(cmdKey|optionKey), toolLetters.contains(letter) {
            throw ServiceError.unavailable(MacText.toolConflict)
        }
        if modifiers == UInt32(cmdKey|controlKey), ["1","2","3"].contains(letter) {
            throw ServiceError.unavailable(MacText.captureConflict)
        }
    }
}

@MainActor public final class MacHotkey: HotkeyService {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (() -> Void)?
    private static var nextID: UInt32=1
    private(set) var activeID: UInt32?
    public init() {}
    public func register(key: UInt32, modifiers: UInt32, action: @escaping () -> Void) throws {
        try register(key:key,modifiers:modifiers,exclusiveRecordingStop:false,action:action)
    }
    /// Temporarily claims the macOS screenshot chord only while Capto is recording.
    public func registerRecordingStop(choice: HotkeyChoice = .recordingStopDefault, action: @escaping () -> Void) throws {
        try register(key:choice.key,modifiers:choice.modifiers,exclusiveRecordingStop:choice == .recordingStopDefault,action:action)
    }
    private func register(key: UInt32, modifiers: UInt32, exclusiveRecordingStop: Bool, action: @escaping () -> Void) throws {
        if !exclusiveRecordingStop {
            var symbolic: Unmanaged<CFArray>?
            let copyResult=CopySymbolicHotKeys(&symbolic)
            guard copyResult == noErr, let symbolic else { throw ServiceError.unavailable(String(format:MacText.readKeys,copyResult)) }
            let entries=symbolic.takeRetainedValue() as NSArray as? [[String:Any]] ?? []
            if HotkeyChoice(key:key,modifiers:modifiers,letter:"").conflictsWithSymbolicHotkeys(entries) {
                throw ServiceError.unavailable(MacText.keyUsed)
            }
        }
        // A new ID allows the previous registration to remain valid until the OS accepts this one.
        Self.nextID &+= 1
        let candidateID=Self.nextID
        var candidate: EventHotKeyRef?
        let result=RegisterEventHotKey(key,modifiers,EventHotKeyID(signature:0x4350544F,id:candidateID),GetApplicationEventTarget(),exclusiveRecordingStop ? UInt32(kEventHotKeyExclusive) : 0,&candidate)
        guard result == noErr, let candidate else { throw ServiceError.unavailable(String(format:MacText.registerKey,result)) }
        if handler == nil {
            var type=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
            let installed=InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                var keyID=EventHotKeyID()
                guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&keyID) == noErr else { return OSStatus(eventNotHandledErr) }
                let owner=Unmanaged<MacHotkey>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated { owner.dispatch(keyID) ? noErr : OSStatus(eventNotHandledErr) }
            },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
            if installed != noErr {
                UnregisterEventHotKey(candidate)
                throw ServiceError.unavailable(String(format:MacText.listenKey,installed))
            }
        }
        if let old=hotKey { UnregisterEventHotKey(old) }
        hotKey=candidate; activeID=candidateID; self.action=action
    }
    func dispatch(_ keyID: EventHotKeyID) -> Bool {
        guard keyID.signature == 0x4350544F, keyID.id == activeID else { return false }
        action?(); return true
    }
    public func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey=nil; handler=nil; action=nil; activeID=nil
    }
}
