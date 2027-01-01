import AppKit
import Carbon
import PlatformContracts

public extension HotkeyChoice {
    static let recordingStopDefault = HotkeyChoice(key: UInt32(kVK_ANSI_5), modifiers: UInt32(cmdKey | shiftKey), letter: "5")
    static let keyNames: [UInt32: String] = {
        let names: [Int: String] = [0:"a",1:"s",2:"d",3:"f",4:"h",5:"g",6:"z",7:"x",8:"c",9:"v",11:"b",12:"q",13:"w",14:"e",15:"r",16:"y",17:"t",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"o",32:"u",33:"[",34:"i",35:"p",37:"l",38:"j",39:"'",40:"k",41:";",42:"\\",43:",",44:"/",45:"n",46:"m",47:".",50:"`",122:"f1",120:"f2",99:"f3",118:"f4",96:"f5",97:"f6",98:"f7",100:"f8",101:"f9",109:"f10",103:"f11",111:"f12",105:"f13",107:"f14",113:"f15",106:"f16",64:"f17",79:"f18",80:"f19",90:"f20"]
        return Dictionary(uniqueKeysWithValues: names.map { (UInt32($0.key), $0.value) })
    }()
    var flags: NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        for (carbon, flag) in [(cmdKey,NSEvent.ModifierFlags.command),(optionKey,.option),(controlKey,.control),(shiftKey,.shift)] where modifiers & UInt32(carbon) != 0 { result.insert(flag) }
        return result
    }
    var menuKey: String {
        if letter.hasPrefix("f"), let number = Int(letter.dropFirst()), (1...20).contains(number) { return String(UnicodeScalar(0xF704 + number - 1)!) }
        return letter
    }
    func matches(_ event: NSEvent) -> Bool { key == UInt32(event.keyCode) && flags == event.modifierFlags.intersection([.command,.option,.control,.shift]) }
    static func recorded(_ event: NSEvent) -> HotkeyChoice {
        var modifiers: UInt32 = 0
        for (flag, carbon) in [(NSEvent.ModifierFlags.command,cmdKey),(.option,optionKey),(.control,controlKey),(.shift,shiftKey)] where event.modifierFlags.contains(flag) { modifiers |= UInt32(carbon) }
        return .init(key: UInt32(event.keyCode), modifiers: modifiers, letter: keyNames[UInt32(event.keyCode)] ?? "")
    }
    func validateCustom(global: Bool = false) throws {
        guard modifiers & ~UInt32(cmdKey | optionKey | controlKey | shiftKey) == 0, Self.keyNames[key] == letter else { throw ServiceError.unavailable(MacText.supportedKey) }
        if global && !flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) { throw ServiceError.unavailable(MacText.globalModifier) }
    }
    func sameChord(as other: HotkeyChoice) -> Bool { key == other.key && modifiers == other.modifiers }
}

/// A single serialized tool map makes clearing and applying the entire draft atomic.
public final class ShortcutPreferences {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var tools: [String: HotkeyChoice] {
        if let data = defaults.data(forKey: "toolShortcutsV2") { return (try? JSONDecoder().decode([String:HotkeyChoice].self, from: data)) ?? [:] }
        let old = defaults.dictionary(forKey: "toolKeys") as? [String:String] ?? [:]
        return old.reduce(into: [:]) { result, entry in
            if let code = HotkeyChoice.keyNames.first(where: { $0.value == entry.value.lowercased() && entry.value.count == 1 })?.key {
                result[entry.key] = .init(key: code, modifiers: UInt32(cmdKey | optionKey), letter: entry.value)
            }
        }
    }
    public func saveTools(_ values: [String: HotkeyChoice]) throws {
        let data = try JSONEncoder().encode(values)
        defaults.set(data, forKey: "toolShortcutsV2"); defaults.removeObject(forKey: "toolKeys")
    }
    public var recordingStop: HotkeyChoice? {
        if defaults.bool(forKey: "recordingStopDisabled") { return nil }
        if let data = defaults.data(forKey: "recordingStopShortcut"), let choice = try? JSONDecoder().decode(HotkeyChoice.self, from: data) { return choice }
        return .recordingStopDefault
    }
    public func saveRecordingStop(_ choice: HotkeyChoice?) throws {
        let data = try choice.map { try JSONEncoder().encode($0) }
        defaults.set(data, forKey: "recordingStopShortcut"); defaults.set(choice == nil, forKey: "recordingStopDisabled")
    }
    public static func validateTools(_ values: [String:HotkeyChoice], conflicts: [HotkeyChoice]) throws {
        var seen: [HotkeyChoice] = []
        for choice in values.values {
            try choice.validateCustom()
            guard !(seen + conflicts).contains(where: { $0.sameChord(as: choice) }) else { throw ServiceError.unavailable(MacText.keyConflict) }
            seen.append(choice)
        }
    }
}
