#if DEBUG
/// Capabilities strings of other Evnia models, for tests of how the app treats an Unconfirmed model.
extension SimulatedMonitor {
    /// The 34M2C8600's string as Evnia Precision Center 1.13.0 cached it, from EPC4Linux's
    /// reverse-engineering notes (docs/re/06-monitor-features-vcp.md, section 4.8), double space included.
    static let capabilities34M2C8600 =
        "(prot(monitor)type(LCD)model(34M2C8600MV)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 08 0B 0C 10 12 "
        + "14(02 04 05 06 07 08 0A 0B 0D ) 16 18 1A 52 54(00 01) 60(11 12 0F 15 21 22 2F 35 ) 62 6C 6E 70 "
        + "72(50 64 78 8C A0) 86(01 0A 12 13 14 15 16 17 18 19 1A 1B 23)87 8D(01 02) A4 A5 AC AE B2 B6 C0 C6 C8 "
        + "CA(01 02) CC(01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 12 14 16 17 1A 1E 24) D6(01 04 05) DA(00 02) "
        + "DC(00 01 03 04 05 06 07 08 0B 0E 11 20 21 22 23 24 30 33 51 E2) DF E9(00 02) E0(01 02 03 05) "
        + "E2A000(46 47 48 49 4A 4B) E2A001(00 01 02 03 04) E2A004(00 01 02) E2A006(00 01 02 03) E2A007(00 01) "
        + "E2A008(00 01) E2A009(01 02 03 04 05 06 07) E2A00A E2A00B E2A00C E2A00D E2A00E E2A00F "
        + "E2A010(00 01 02 03 04) E2A011(00 01 02 03 04) E2A012(00 01) E2A013(00 01) E2A015(00 01 02) "
        + "E2A016(00 01) E2A017(00 01) E2A019(00 01 02 03 04 05 06 07) "
        + "E2A01A(00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D) E2A01B(00 01 02 03) E2A01C(00 01 02) "
        + "E2A01D(00 01 02) E2A020(02 03 04  0F) E2A024(00 01 02 03 04) E2A034(00 02 03 04) E2A035(00 02 03) "
        + "E2A036(00 01) E2A038(01) E2A039 E2A040(00 01) E2A041(00 01 02) "
        + "E2A042(30 31 32 33 34 35 36 37 38 39 3A 3B 3C 3D 3E 3F) E2A043(00 01) E2A044(00 01 02 03) EC(01 02 03) "
        + "ED(00 01) F0(00 01) F2(00 01 02 03 04) F6(01) F7(42)FD FF)mswhql(1)asset_eep(40)mccs_ver(2.2))"

    /// An OLED string assembled from the 49M2C8900L codes FreEvnia documents (PROTOCOL.md), laid out
    /// like the 34M2C8600's. Not captured from a monitor: no 49M2C8900L or 42M2N8900 string is public.
    static let capabilitiesOLED =
        "(prot(monitor)type(LCD)model(49M2C8900L)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 08 0B 0C 10 12 "
        + "14(02 04 05 06 07 08 0A 0B 0D) 52 60(0F 11 12 15 21 22 35) 62 6C 6E 70 87 8D(01 02) A4 A5 AC AE B2 B6 "
        + "C0 C6 C8 CA(01 02) CC(01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 12 14 16 17 1A 1E 24) D6(01 04 05) "
        + "DA(00 02) DC(00 01 03 04 05 06 07 08 0B 0E 11 20 21 22 23 24 30 51 E2) DF E0(01 02 03 05) E9(00 02) "
        + "EC(01 02 03) ED(00 01) F2(00 01 02 03 04) F6(01) F7(42) E2A004(00 01 02) E2A006(00 01 02 03) "
        + "E2A017(00 01) E2A019(00 01 02 03 04 05 06 07) E2A01A(00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D) "
        + "E2A01B(00 02 04) E2A01C(00 01 02) E2A01D(00 01 02) E2A025(00 01) E2A034(00 02 03 04) E2A035(00 02 03) "
        + "E2A036(01) E2A038(01) E2A040(00 01) E2A043(00 01) E2A044(00 01 02 03) E2A048(00 01 02) "
        + "E2A049(00 01 02 03) E2A04A(00 01 02 03) E2A04B(00 01) E2A050 E2A051 E2A053 FD FF)mccs_ver(2.2))"
}

/// Unconfirmed models a Simulated monitor can stand for.
package enum SimulatedModel: CaseIterable, Sendable {
    /// The 34M2C8600 with its captured Capabilities string.
    case qdOLED34
    /// An OLED with the assembled 49M2C8900L-style string, showing SmartImage Console (17).
    case oled49

    var target: Target {
        switch self {
        case .qdOLED34:
            Target(
                display: Display(
                    name: "PHL 34M2C8600", manufacturer: "PHL", vendor: 0x410C, product: 0xC29F, edid: "simulated-34",
                    port: 1),
                proxyID: 0, displayID: 0xE71A_0002)
        case .oled49:
            Target(
                display: Display(
                    name: "PHL 49M2C8900", manufacturer: "PHL", vendor: 0x410C, product: 0xC320, edid: "simulated-49",
                    port: 1),
                proxyID: 0, displayID: 0xE71A_0003)
        }
    }

    var capabilities: String {
        switch self {
        case .qdOLED34: SimulatedMonitor.capabilities34M2C8600
        case .oled49: SimulatedMonitor.capabilitiesOLED
        }
    }

    /// The Confirmed model's Settings with this model's SmartImage and OLED care. Codes the model doesn't
    /// list, such as Smart MBR, still answer, so a test can tell the app never asked.
    var settings: [UInt32: SimulatedMonitor.Setting] {
        var settings = SimulatedMonitor.defaults
        settings[0xDC] = .init(current: self == .oled49 ? 17 : 0, maximum: 0xE2)
        for code: UInt32 in [0xE2A034, 0xE2A035, 0xE2A036, 0xE2A037, 0xE2A043] {
            settings[code] = .init(current: 0, maximum: 4)
        }
        return settings
    }
}

extension SimulatedMonitor {
    package convenience init(model: SimulatedModel) {
        self.init(settings: model.settings)
        currentTarget = model.target
        capabilities = model.capabilities
    }
}
#endif
