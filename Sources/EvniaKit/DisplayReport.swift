import Foundation

/// One request the Display report may send: a Get or a Capabilities Request. There is no Set case,
/// so the report cannot build a frame that changes a display.
enum ReportRequest: Equatable {
    case standard(UInt8)
    case philips(UInt8)
    case capabilities(offset: UInt16)

    var frame: [UInt8] {
        switch self {
        case .standard(let code): DDC.query(code: code, extended: false)
        case .philips(let code): DDC.query(code: code, extended: true)
        case .capabilities(let offset): DDC.capabilities(offset: offset)
        }
    }

    fileprivate var beforeRead: Duration {
        switch self {
        case .standard: GetWait.standard.beforeRead
        case .philips: GetWait.extended.beforeRead
        case .capabilities: .milliseconds(100)
        }
    }

    fileprivate var afterRead: Duration {
        switch self {
        case .standard: GetWait.standard.afterRead
        case .philips: GetWait.extended.afterRead
        case .capabilities: .milliseconds(50)
        }
    }

    /// A Capabilities Reply carries up to 32 bytes of the string plus six bytes of framing.
    fileprivate var replyLength: Int {
        if case .capabilities = self { 38 } else { 11 }
    }
}

/// A link that can only send `ReportRequest`s.
struct ReportLink {
    let link: any DDCLink

    func reply(to request: ReportRequest) throws(MonitorError) -> [UInt8] {
        try link.write(request.frame, settle: request.beforeRead)
        return try link.read(length: request.replyLength, settle: request.afterRead)
    }

    func reading(_ code: UInt8) -> Result<Reading, MonitorError> {
        Result { () throws(MonitorError) in try DDC.decode(reply(to: .standard(code)), echo: code) }
    }
}

/// The Diagnostic's read-only report on every external display, for adding another Evnia model.
package struct DisplayReport: Sendable {
    /// Standard VCP codes the app reads, in catalogue order.
    static let standardCodes: [(code: UInt8, name: String)] = {
        var seen = Set<UInt8>()
        let features = Feature.allCases.map { ($0.rawValue, "\($0)") }
        let items = Item.allCases.filter { !$0.extended }.map { ($0.code, "\($0)") }
        return (features + items).filter { seen.insert($0.0).inserted }
    }()

    /// Philips extension codes the app reads, as the byte after `E2 A0`.
    static let philipsCodes: [(code: UInt8, name: String)] =
        Item.allCases.filter(\.extended).map { ($0.code, "\($0)") }
        + AmbiglowItem.allCases.map { ($0.rawValue, "ambiglow \($0)") }

    struct Entry: Sendable {
        let display: Display
        let access: Access
    }

    enum Access: Sendable {
        case skipped(String)
        case read(Readings)
    }

    struct Readings: Sendable {
        let capabilities: Result<String, MonitorError>
        let standard: [StandardRead]
        let philips: [PhilipsRead]
    }

    struct StandardRead: Sendable {
        let code: UInt8
        let name: String
        let value: Result<Reading, MonitorError>
    }

    /// One Philips extension code read twice, each time right after a different Marker read.
    struct PhilipsRead: Sendable {
        let code: UInt8
        let name: String
        let passes: [Pass]

        struct Pass: Sendable {
            let marker: Result<Reading, MonitorError>
            let value: Result<Reading, MonitorError>
        }

        /// Both passes answered, both Marker reads named themselves, and the two replies agree.
        var consistent: Bool {
            guard passes.count == 2, passes.allSatisfy({ (try? $0.marker.get()) != nil }),
                let first = try? passes[0].value.get(), let second = try? passes[1].value.get()
            else { return false }
            return first == second
        }
    }

    let entries: [Entry]

    static func collect(over transport: any DDCTransport) throws -> DisplayReport {
        let surveyed = try transport.survey()
        var entries: [Entry] = []
        for item in surveyed {
            try Task.checkCancellation()
            entries.append(Entry(display: item.display, access: access(to: item, over: transport)))
        }
        guard try transport.survey() == surveyed else { throw MonitorError.connectionChanged }
        return DisplayReport(entries: entries)
    }

    private static func access(to item: SurveyedDisplay, over transport: any DDCTransport) -> Access {
        // Only Philips displays get any DDC traffic; the Philips extension frames mean nothing to others.
        guard item.display.manufacturer == "PHL" else { return .skipped("not a Philips display, so nothing was sent") }
        guard let proxy = item.proxyID else { return .skipped("no single DDC service on this display's port") }
        let link: ReportLink
        do { link = ReportLink(link: try transport.open(proxy: proxy)) } catch {
            return .skipped("could not open the DDC service (\(error))")
        }
        return .read(
            Readings(
                capabilities: capabilities(on: link),
                standard: standardCodes.map { StandardRead(code: $0.code, name: $0.name, value: link.reading($0.code)) },
                philips: philipsCodes.enumerated().map { index, item in
                    let markers: [Feature] = [.brightness, .contrast, .volume]
                    return philips(
                        item.code, name: item.name,
                        markers: [markers[index % 3], markers[(index + 1) % 3]], on: link)
                }
            ))
    }

    /// Philips replies don't echo the code. A Marker read just before each one turns a lagged reply
    /// into a standard reply, which the 0xE2 echo check rejects. The markers rotate from code to code,
    /// so a reply that lags by a whole code's reads also lands on a marker with the wrong name.
    private static func philips(_ code: UInt8, name: String, markers: [Feature], on link: ReportLink) -> PhilipsRead {
        let passes = markers.map { marker in
            PhilipsRead.Pass(
                marker: link.reading(marker.rawValue),
                value: Result { () throws(MonitorError) in try DDC.decode(link.reply(to: .philips(code)), echo: 0xE2) }
            )
        }
        return PhilipsRead(code: code, name: name, passes: passes)
    }

    static func capabilities(on link: ReportLink) -> Result<String, MonitorError> {
        var data: [UInt8] = []
        while data.count < 4096 {
            let offset = UInt16(data.count)
            var fragment: [UInt8]?
            var failure = MonitorError.invalidReply
            // Only this Get-type request is repeated; a reply for another offset shows as a mismatch.
            for _ in 1...3 where fragment == nil {
                do { fragment = try DDC.capabilityFragment(link.reply(to: .capabilities(offset: offset)), offset: offset) } catch {
                    failure = error
                }
            }
            guard let fragment else { return .failure(failure) }
            if fragment.isEmpty { break }
            data += fragment
            if fragment.contains(0) { break }
        }
        return .success(String(decoding: data.prefix { $0 != 0 }, as: UTF8.self))
    }
}

extension DisplayReport {
    /// Markdown for a GitHub issue. `mac` describes this Mac and macOS.
    package func markdown(mac: String) -> String {
        var lines = [
            "### EvniaOSS display report (read-only)",
            "",
            "Sent only DDC/CI Get and Capabilities requests. Nothing was written to any display.",
            "",
            "- Mac: \(mac)",
            "- External displays: \(entries.count)",
        ]
        if entries.isEmpty {
            lines += ["", "No external display found. Connect the monitor and run the report again."]
        }
        for (index, entry) in entries.enumerated() {
            lines += [""] + entry.markdown(number: index + 1)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension DisplayReport.Entry {
    fileprivate var support: String {
        if display.isMonitorModel { return "confirmed model" }
        if display.evniaModel != nil {
            return "unconfirmed model: experimental, changes only brightness, contrast and volume, shows other settings view-only"
        }
        return "not supported; not a recognised Philips Evnia"
    }

    fileprivate func markdown(number: Int) -> [String] {
        let id = display.manufacturer + String(format: "%04X", display.product)
        var lines = [
            "#### Display \(number): \(display.name.isEmpty ? "(no EDID name)" : display.name)",
            "",
            "- EDID: manufacturer \(display.manufacturer.isEmpty ? "?" : display.manufacturer), "
                + String(format: "product 0x%04X (%@), vendor 0x%04X", display.product, id, display.vendor),
            "- EvniaOSS: " + support,
        ]
        switch access {
        case .skipped(let reason):
            lines.append("- DDC/CI: not read, \(reason)")
        case .read(let readings):
            lines.append("- DDC/CI: read")
            lines += readings.markdown
        }
        return lines
    }
}

extension DisplayReport.Readings {
    fileprivate var markdown: [String] {
        var lines = [""]
        switch capabilities {
        case .success(let string):
            lines += ["Capabilities (\(string.utf8.count) characters):", "", "```text", string, "```"]
        case .failure(let error):
            lines.append("Capabilities: unavailable (\(error))")
        }
        lines += ["", "| VCP | Setting | Current | Maximum | Reply |", "|---|---|---|---|---|"]
        for read in standard {
            let code = String(format: "%02X", read.code)
            switch read.value {
            case .success(let reading):
                lines.append("| \(code) | \(read.name) | \(reading.current) | \(reading.maximum) | `\(hex(reading.reply))` |")
            case .failure(let error):
                lines.append("| \(code) | \(read.name) | \(error) | | |")
            }
        }
        lines += ["", "| Philips | Setting | Read 1 | Read 2 | Agree |", "|---|---|---|---|---|"]
        for read in philips {
            let passes = read.passes.map { pass -> String in
                let marker = (try? pass.marker.get()) == nil ? " (marker failed)" : ""
                switch pass.value {
                case .success(let reading): return "\(reading.current) of \(reading.maximum) `\(hex(reading.reply))`\(marker)"
                case .failure(let error): return "\(error)\(marker)"
                }
            }
            lines.append(
                String(format: "| E2A0%02X | ", read.code)
                    + "\(read.name) | \(passes.joined(separator: " | ")) | \(read.consistent ? "yes" : "no") |")
        }
        return lines
    }
}
