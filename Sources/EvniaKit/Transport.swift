import CDisplay
import Foundation
import IOKit

/// Moves raw DDC/CI frames to and from one monitor. It knows nothing about VCP codes.
/// Each step carries its own settle wait so a simulated monitor can record it instead of sleeping.
protocol DDCTransport: Sendable {
    /// Finds the single supported monitor. Reads the registry only; nothing goes on the wire.
    func locate() throws -> Target
    func open(_ target: Target) throws -> any DDCLink
}

protocol DDCLink {
    /// The wait runs even when the write reports an error: a failed write may still have reached the monitor.
    func write(_ frame: [UInt8], settle: Duration) throws(MonitorError)
    /// Returns one 11-byte reply. The wait runs even when the read fails.
    func read(settle: Duration) throws(MonitorError) -> [UInt8]
}

struct IOKitTransport: DDCTransport {
    func locate() throws -> Target {
        #if EVNIA_PAUSED || EVNIA_FIXTURE
        throw MonitorError.serviceUnavailable
        #else
        try Target.discover()
        #endif
    }

    func open(_ target: Target) throws -> any DDCLink {
        let proxy = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(target.proxyID))
        guard proxy != 0 else { throw MonitorError.serviceUnavailable }
        defer { IOObjectRelease(proxy) }
        guard let service = IOAVServiceCreateWithService(nil, proxy) else {
            throw MonitorError.serviceUnavailable
        }
        return Link(service: service)
    }

    private struct Link: DDCLink {
        let service: CFTypeRef

        func write(_ frame: [UInt8], settle: Duration) throws(MonitorError) {
            defer { pause(settle) }
            let result = IOAVServiceWriteI2C(service, 0x37, 0x51, frame, UInt32(frame.count))
            guard result == 0 else { throw .transport(result) }
        }

        func read(settle: Duration) throws(MonitorError) -> [UInt8] {
            defer { pause(settle) }
            // The AV service transfers 12 bytes; only the first 11 form the VCP reply.
            var buffer = [UInt8](repeating: 0, count: 12)
            let result = IOAVServiceReadI2C(service, 0x37, 0x51, &buffer, 12)
            guard result == 0 else { throw .transport(result) }
            return Array(buffer.prefix(11))
        }

        private func pause(_ wait: Duration) {
            guard wait > .zero else { return }
            let (seconds, attoseconds) = wait.components
            Thread.sleep(forTimeInterval: Double(seconds) + Double(attoseconds) / 1e18)
        }
    }
}
