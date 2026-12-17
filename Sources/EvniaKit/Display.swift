import CoreGraphics
import Foundation
import IOKit
import CDisplay

struct Display: Equatable {
    let name: String
    let manufacturer: String
    let vendor: Int
    let product: Int
    let edid: String
    let port: Int?

    static func unique(_ displays: [Display]) throws -> Display {
        let matches = displays.filter {
            $0.vendor == 0x410C && $0.product == 0xC461
        }
        guard let display = matches.first else { throw MonitorError.targetMissing }
        guard matches.count == 1 else { throw MonitorError.ambiguousTarget }
        guard display.name == "34M2C5601QA", display.manufacturer == "PHL",
              !display.edid.isEmpty, display.port != nil
        else { throw MonitorError.targetMissing }
        return display
    }
}

struct Target: Equatable {
    let display: Display
    let proxyID: UInt64
    let displayID: CGDirectDisplayID

    static func discover() throws -> Target {
        let displays: [Display] = try entries("IOMobileFramebuffer") { entry in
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
        let display = try Display.unique(displays)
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

        let proxies: [UInt64] = try entries("DCPAVServiceProxy") { entry in
            guard property(entry, "Location") as? String == "External",
                  port(entry, prefix: "dcpext") == display.port else { return nil }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else {
                throw MonitorError.serviceUnavailable
            }
            return id
        }
        guard let id = proxies.first else { throw MonitorError.serviceUnavailable }
        guard proxies.count == 1 else { throw MonitorError.ambiguousTarget }
        return Target(display: display, proxyID: id, displayID: displayID)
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
