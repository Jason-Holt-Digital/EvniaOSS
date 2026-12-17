import CDisplay
import Foundation
import IOKit

/// Moves raw DDC/CI frames to and from one monitor. It knows nothing about VCP codes.
/// Each step carries its own settle wait so a simulated monitor can record it instead of sleeping.
protocol DDCTransport: Sendable {
    /// Finds the single supported monitor. Reads the registry only; nothing goes on the wire.
    func locate() throws -> Target
    /// Lists every external display, whatever its model. Reads the registry only; nothing goes on the wire.
    func survey() throws -> [SurveyedDisplay]
    func open(proxy: UInt64) throws -> any DDCLink
}

protocol DDCLink {
    /// The wait runs even when the write reports an error: a failed write may still have reached the monitor.
    func write(_ frame: [UInt8], settle: Duration) throws(MonitorError)
    /// Returns the first `length` bytes the monitor sends. The wait runs even when the read fails.
    func read(length: Int, settle: Duration) throws(MonitorError) -> [UInt8]
}

extension DDCLink {
    /// Returns one 11-byte VCP reply.
    func read(settle: Duration) throws(MonitorError) -> [UInt8] {
        try read(length: 11, settle: settle)
    }
}

struct IOKitTransport: DDCTransport {
    func locate() throws -> Target {
        #if EVNIA_PAUSED || EVNIA_FIXTURE
        throw MonitorError.serviceUnavailable
        #else
        try Target.discover()
        #endif
    }

    func survey() throws -> [SurveyedDisplay] {
        #if EVNIA_PAUSED || EVNIA_FIXTURE
        throw MonitorError.serviceUnavailable
        #else
        try Target.survey()
        #endif
    }

    func open(proxy proxyID: UInt64) throws -> any DDCLink {
        let proxy = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(proxyID))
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

        func read(length: Int, settle: Duration) throws(MonitorError) -> [UInt8] {
            defer { pause(settle) }
            // The AV service transfers one byte more than the reply, as 12 bytes for an 11-byte VCP reply.
            var buffer = [UInt8](repeating: 0, count: length + 1)
            let result = IOAVServiceReadI2C(service, 0x37, 0x51, &buffer, UInt32(buffer.count))
            guard result == 0 else { throw .transport(result) }
            return Array(buffer.prefix(length))
        }

        private func pause(_ wait: Duration) {
            guard wait > .zero else { return }
            let (seconds, attoseconds) = wait.components
            Thread.sleep(forTimeInterval: Double(seconds) + Double(attoseconds) / 1e18)
        }
    }
}
