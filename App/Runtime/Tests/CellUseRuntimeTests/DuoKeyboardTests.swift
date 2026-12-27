#if os(macOS)
import DeviceHubCore
import DeviceHubTransport
import Testing

// Use the actual DeviceHub map that serializes the Swift key into a USB usage.
@Test func duoKeyboardPasteAndReturnUseDifferentUsages() throws {
    let paste = try NativeKeyboardMap.translate(KeyCommand(key:.character("v"),phase:.press,modifiers:.command))
    #expect(paste.usage == 0x19)
    #expect(paste.modifiers.rawValue == 0x08)
    let enter = try NativeKeyboardMap.translate(KeyCommand(key:.return,phase:.press,modifiers:[]))
    #expect(enter.usage == 0x28)
    #expect(enter.modifiers.rawValue == 0)
}

@Test func duoSearchNeverSynthesizesCommandOrReturn() throws {
    let query = try "skydive82".map {
        try NativeKeyboardMap.translate(KeyCommand(key:.character($0),phase:.press,modifiers:[]))
    }
    #expect(query.map(\.usage) == [0x16,0x0e,0x1c,0x07,0x0c,0x19,0x08,0x25,0x1f])
    #expect(query.allSatisfy { $0.modifiers.isEmpty })
    for scalar in UInt8(32)...126 {
        let character = Character(UnicodeScalar(scalar))
        let report = try NativeKeyboardMap.translate(KeyCommand(key:.character(character),phase:.press,modifiers:[]))
        #expect(report.modifiers.isEmpty || report.modifiers == .shift)
        #expect(report.usage != 0x28)
    }
}
#endif
