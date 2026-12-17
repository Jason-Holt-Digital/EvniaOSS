/// The capabilities string a Monitor reports: the VCP codes it lists, each with the values it names.
/// Philips extension codes appear as three bytes, such as `E2A019(00 01 02)`.
package struct Capabilities: Sendable, Equatable {
    /// Listed codes keyed like `Item`: standard codes as themselves, Philips extensions as 0xE2A0xx.
    package let codes: [UInt32: [UInt16]]

    package init(codes: [UInt32: [UInt16]]) {
        self.codes = codes
    }

    package func lists(_ code: UInt32) -> Bool {
        codes[code] != nil
    }

    /// Nil when the string has no `vcp(…)` group, the group lists nothing, or its brackets don't balance.
    package init?(parsing string: String) {
        guard let codes = Self.parse(Array(string.uppercased().utf8)), !codes.isEmpty else { return nil }
        self.codes = codes
    }

    private static func parse(_ text: [UInt8]) -> [UInt32: [UInt16]]? {
        guard let open = vcpGroup(in: text) else { return nil }
        var codes: [UInt32: [UInt16]] = [:]
        var index = open
        var last: UInt32?
        while index < text.count {
            let byte = text[index]
            if byte == UInt8(ascii: ")") { return codes }
            if byte == UInt8(ascii: "(") {
                guard let (listed, end) = values(in: text, from: index + 1), let code = last else { return nil }
                // Some models list a code twice; keep every value either listing names.
                for value in listed where !(codes[code] ?? []).contains(value) { codes[code, default: []].append(value) }
                index = end + 1
                continue
            }
            if isHex(byte) {
                let run = hexRun(in: text, from: index)
                guard let parsed = Self.codes(run) else { return nil }
                for code in parsed where codes[code] == nil { codes[code] = [] }
                last = parsed.last
                index += run.count
                continue
            }
            index += 1
        }
        return nil
    }

    /// The index just after `VCP(`. A name character before it means another group, such as `MCCS_VCP(`.
    private static func vcpGroup(in text: [UInt8]) -> Int? {
        let key = Array("VCP(".utf8)
        let start = text.indices.dropLast(key.count - 1).first { index in
            text[index..<index + key.count].elementsEqual(key)
                && (index == 0 || !isNameCharacter(text[index - 1]))
        }
        return start.map { $0 + key.count }
    }

    private static func isNameCharacter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            || byte == UInt8(ascii: "_")
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte)
    }

    private static func hexRun(in text: [UInt8], from start: Int) -> [UInt8] {
        Array(text[start...].prefix(while: isHex))
    }

    private static func number(_ digits: ArraySlice<UInt8>) -> UInt32? {
        UInt32(String(decoding: digits, as: UTF8.self), radix: 16)
    }

    /// One code, a Philips extension code, or codes written without spaces between them.
    private static func codes(_ run: [UInt8]) -> [UInt32]? {
        guard run.count.isMultiple(of: 2) else { return nil }
        if run.count == 6, run.starts(with: Array("E2A0".utf8)) { return number(run[...]).map { [$0] } }
        return stride(from: 0, to: run.count, by: 2).compactMap { number(run[$0..<$0 + 2]) }
    }

    /// The values inside one `( … )` list and the index of its closing bracket.
    private static func values(in text: [UInt8], from start: Int) -> ([UInt16], Int)? {
        var values: [UInt16] = []
        var index = start
        while index < text.count {
            let byte = text[index]
            if byte == UInt8(ascii: ")") { return (values, index) }
            if byte == UInt8(ascii: "(") { return nil }
            if isHex(byte) {
                let run = hexRun(in: text, from: index)
                guard run.count.isMultiple(of: 2) else { return nil }
                let width = run.count == 4 ? 4 : 2
                for offset in stride(from: 0, to: run.count, by: width) {
                    if let value = number(run[offset..<offset + width]), !values.contains(UInt16(value)) {
                        values.append(UInt16(value))
                    }
                }
                index += run.count
                continue
            }
            index += 1
        }
        return nil
    }
}

/// What the app may do on the Monitor it found (ADR 0004).
package enum ModelSupport: Sendable, Equatable {
    /// The Confirmed model: every Setting and Change the app offers.
    case confirmed
    /// An Unconfirmed model: the app reads only what its Capabilities string lists and changes only Levels.
    case unconfirmed(Capabilities)

    /// Whether the app may read `code`, keyed like `Item`.
    func reads(_ code: UInt32) -> Bool {
        guard case .unconfirmed(let capabilities) = self else { return true }
        return capabilities.lists(code)
    }

    /// The items of a page this model shows. Philips extension reads need a SmartImage Marker read
    /// between their two passes, so they are left out when the model doesn't list SmartImage.
    func shown(_ items: [Item]) -> [Item] {
        let listed = items.filter { reads($0.rawValue) }
        return reads(Item.profile.rawValue) ? listed : listed.filter { !$0.extended }
    }
}
