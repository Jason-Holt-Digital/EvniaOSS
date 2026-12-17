import CDisplay
import CoreGraphics
import Foundation
import IOKit

struct Display: Equatable {
    let name: String
    let manufacturer: String
    let vendor: Int
    let product: Int
    let edid: String
    let port: Int?

    static let monitorVendor = 0x410C, monitorProduct = 0xC461, monitorName = "34M2C5601QA"

    /// Whether the EDID names the one model EvniaOSS controls. `unique` adds the connection checks.
    var isMonitorModel: Bool {
        vendor == Self.monitorVendor && product == Self.monitorProduct
            && name == Self.monitorName && manufacturer == "PHL"
    }

    /// The Evnia model name in the EDID without its `PHL ` prefix, such as `42M2N8900`, or nil when the
    /// display isn't an Evnia. EDID names stop at 13 characters, so `PHL 49M2C8900L` arrives as `PHL 49M2C8900`.
    /// Generation M1 names such as `27M1N5500` are left out: Philips also used them for Momentum displays.
    var evniaModel: String? {
        guard manufacturer == "PHL", vendor == Self.monitorVendor else { return nil }
        let model = name.hasPrefix("PHL ") ? String(name.dropFirst(4)) : name
        return model.wholeMatch(of: /[0-9]{2}M[2-9][A-Z][0-9]{4}[A-Z0-9]*/) == nil ? nil : model
    }

    /// The Monitor: the one Confirmed model when a PHLC461 is connected, as before; otherwise the one Evnia.
    static func unique(_ displays: [Display]) throws -> Display {
        let confirmed = displays.filter {
            $0.vendor == monitorVendor && $0.product == monitorProduct
        }
        let matches = confirmed.isEmpty ? displays.filter { $0.evniaModel != nil } : confirmed
        guard let display = matches.first else { throw MonitorError.targetMissing }
        guard matches.count == 1 else { throw MonitorError.ambiguousTarget }
        guard confirmed.isEmpty || display.isMonitorModel, !display.edid.isEmpty, display.port != nil
        else { throw MonitorError.targetMissing }
        return display
    }
}

/// An external display as the registry lists it, before any check that it is the Monitor.
struct SurveyedDisplay: Equatable {
    let display: Display
    /// The `DCPAVServiceProxy` on the same port, or nil when there is none or more than one.
    let proxyID: UInt64?
}

struct Target: Equatable {
    let display: Display
    let proxyID: UInt64
    let displayID: CGDirectDisplayID

    static func discover() throws -> Target {
        let display = try Display.unique(externalDisplays())
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            throw MonitorError.targetMissing
        }
        var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &online, &count) == .success else {
            throw MonitorError.serviceUnavailable
        }
        let matches = online.prefix(Int(count)).filter {
            CGDisplayVendorNumber($0) == display.vendor && CGDisplayModelNumber($0) == display.product
        }
        guard let displayID = matches.first else { throw MonitorError.targetMissing }
        guard matches.count == 1 else { throw MonitorError.ambiguousTarget }

        let proxies = try proxies(on: display.port)
        guard let id = proxies.first else { throw MonitorError.serviceUnavailable }
        guard proxies.count == 1 else { throw MonitorError.ambiguousTarget }
        return Target(display: display, proxyID: id, displayID: displayID)
    }

    /// Every external display, whatever its model, with the DDC service on its port when there is exactly one.
    /// Reads the registry only. A display whose service can't be read is listed without one.
    static func survey() throws -> [SurveyedDisplay] {
        try externalDisplays().map { display in
            let matches = display.port == nil ? [] : (try? proxies(on: display.port)) ?? []
            return SurveyedDisplay(display: display, proxyID: matches.count == 1 ? matches[0] : nil)
        }
    }

    private static func externalDisplays() throws -> [Display] {
        try entries("IOMobileFramebuffer") { entry in
            guard property(entry, "external") as? Bool == true,
                let attributes = property(entry, "DisplayAttributes") as? [String: Any],
                let product = attributes["ProductAttributes"] as? [String: Any],
                let vendor = product["LegacyManufacturerID"] as? Int,
                let model = product["ProductID"] as? Int
            else { return nil }
            return Display(
                name: product["ProductName"] as? String ?? "",
                manufacturer: product["ManufacturerID"] as? String ?? "",
                vendor: vendor, product: model,
                edid: property(entry, "EDID UUID") as? String ?? "",
                port: port(entry, prefix: "dispext")
            )
        }
    }

    /// External DDC services on one port. Other ports' services are skipped before their IDs are read,
    /// so another display's service can't make this one fail.
    private static func proxies(on number: Int?) throws -> [UInt64] {
        try entries("DCPAVServiceProxy") { entry in
            guard property(entry, "Location") as? String == "External",
                port(entry, prefix: "dcpext") == number
            else { return nil }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else {
                throw MonitorError.serviceUnavailable
            }
            return id
        }
    }

    // On Apple silicon, dispextN and dcpextN are sibling controllers, not parent and child.
    private static func port(_ entry: io_service_t, prefix: String) -> Int? {
        guard let path = IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue() as String?
        else { return nil }
        guard let component = path.split(separator: "/").first(where: { $0.hasPrefix(prefix) })
        else { return nil }
        return Int(component.dropFirst(prefix.count).prefix { $0 != "@" })
    }

    private static func property(_ entry: io_service_t, _ name: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, nil, 0)?.takeRetainedValue()
    }

    private static func entries<T>(_ name: String, _ match: (io_service_t) throws -> T?) throws -> [T] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS
        else { throw MonitorError.serviceUnavailable }
        defer { IOObjectRelease(iterator) }
        var results: [T] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let result = try match(entry) { results.append(result) }
        }
        guard IOIteratorIsValid(iterator) != 0 else { throw MonitorError.connectionChanged }
        return results
    }
}
