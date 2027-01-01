import Foundation

enum RoomName {
    /// Return the original spelling of a name that has any visible content.
    static func visible(_ name: String?) -> String? {
        guard let name, name.unicodeScalars.contains(where: { scalar in
            let properties = scalar.properties
            return !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !properties.isDefaultIgnorableCodePoint
                && properties.generalCategory != .format
                && properties.generalCategory != .control
                && scalar.value != 0x2800 // Braille pattern blank
        }) else { return nil }
        return name
    }

    static func display(_ name: String?, roomId: String, oneToOne: Bool, counterpart: String,
                        canonicalAlias: String?, iMessage: IMessageDirect? = nil, rawName: String? = nil) -> String {
        if let iMessage {
            // An explicit Matrix room name is independent of the SDK's generated hero list.
            return visible(rawName) ?? iMessage.contactName ?? iMessage.handle?.label ?? iMessage.counterpart
        }
        if let name = visible(name) { return name }
        guard oneToOne else { return roomId }
        return PhoneNumber.inBridgeIdentifier(counterpart)
            ?? canonicalAlias.flatMap(PhoneNumber.inBridgeIdentifier)
            ?? roomId
    }
}
