import Observation
import SwiftUI

enum RadarTableColorRole: String, CaseIterable, Identifiable {
    case signalTableFill, signalHeaderFill, signalHeaderText, signalGrid, signalBodyText, signalMutedText, signalRowFill, signalActionAccent
    case sourceTableFill, sourceHeaderFill, sourceHeaderText, sourceGrid, sourceBodyText, sourceMutedText, sourceRowFill, sourceActionAccent
    case headerFill, headerText, grid, bodyText, mutedText
    case price, rise, fall, selectedRow, criticalRow, selectedBorder, panelBorder, chartPurple, chartOrange
    case sourceActive, sourceAttention, sourceInactive, actionAccent

    var id: String { rawValue }
    var key: String { "radar.table.color.\(rawValue).v1" }

    var title: String {
        switch self {
        case .signalTableFill, .sourceTableFill: "Table background"
        case .signalHeaderFill, .sourceHeaderFill: "Header background"
        case .signalHeaderText, .sourceHeaderText: "Header text"
        case .signalGrid, .sourceGrid: "Row and column lines"
        case .signalBodyText, .sourceBodyText: "Table text"
        case .signalMutedText, .sourceMutedText: "Secondary text"
        case .signalRowFill, .sourceRowFill: "Row background"
        case .signalActionAccent, .sourceActionAccent: "Table actions"
        case .headerFill: "Header background"
        case .headerText: "Header text"
        case .grid: "Row and column lines"
        case .bodyText: "Table text"
        case .mutedText: "Secondary text"
        case .price: "Share price"
        case .rise: "Rising signals"
        case .fall: "Falling signals"
        case .selectedRow: "Selected row fill"
        case .selectedBorder: "Selected row border"
        case .panelBorder: "Panel border"
        case .chartPurple: "Chart status text"
        case .chartOrange: "Chart amber text"
        case .criticalRow: "Rapid drop row"
        case .sourceActive: "Active source"
        case .sourceAttention: "Source needing attention"
        case .sourceInactive: "Inactive source"
        case .actionAccent: "Table actions"
        }
    }

    var defaultHexLight: String {
        switch self {
        case .signalTableFill, .sourceTableFill: "FFFFFF"
        case .signalHeaderFill, .sourceHeaderFill: "EAF4FC"
        case .signalHeaderText, .sourceHeaderText: "233A55"
        case .signalGrid, .sourceGrid: "D0D0D0"
        case .panelBorder: "B6B6B6"
        case .selectedBorder: "123A70"
        case .chartPurple: "4F2173"
        case .chartOrange: "794005"
        case .signalBodyText, .sourceBodyText: "17365F"
        case .signalMutedText, .sourceMutedText: "31506B"
        case .signalRowFill, .sourceRowFill: "FFFFFF"
        case .signalActionAccent, .sourceActionAccent: "124C78"
        case .headerFill: "EAF4FC"
        case .headerText: "233A55"
        case .grid: "C5D9ED"
        case .bodyText: "17365F"
        case .mutedText: "31506B"
        case .price: "10366A"
        case .rise: "075C35"
        case .fall: "941E30"
        case .selectedRow: "E8F2FF"
        case .criticalRow: "FFF1D4"
        case .sourceActive: "075C35"
        case .sourceAttention: "794005"
        case .sourceInactive: "495460"
        case .actionAccent: "124C78"
        }
    }

    var defaultHexDark: String {
        switch self {
        case .signalTableFill, .sourceTableFill: "20252B"
        case .signalHeaderFill, .sourceHeaderFill: "30465B"
        case .signalHeaderText, .sourceHeaderText: "FFF1BE"
        case .signalGrid, .sourceGrid: "515151"
        case .panelBorder: "696969"
        case .selectedBorder: "83B7FF"
        case .chartPurple: "DBBDFF"
        case .chartOrange: "FFBE5D"
        case .signalBodyText, .sourceBodyText: "F1F7FF"
        case .signalMutedText, .sourceMutedText: "C7D9EB"
        case .signalRowFill, .sourceRowFill: "20252B"
        case .signalActionAccent, .sourceActionAccent: "6BB8EE"
        case .headerFill: "30465B"
        case .headerText: "FFF1BE"
        case .grid: "4A6077"
        case .bodyText: "F1F7FF"
        case .mutedText: "C7D9EB"
        case .price: "A9D0FF"
        case .rise: "5DD88A"
        case .fall: "FF7474"
        case .selectedRow: "203951"
        case .criticalRow: "4A3523"
        case .sourceActive: "5DE078"
        case .sourceAttention: "FFBE5D"
        case .sourceInactive: "A0A7AE"
        case .actionAccent: "6BB8EE"
        }
    }

    func defaultColor(dark: Bool) -> Color {
        switch self {
        case .signalTableFill, .signalRowFill:
            #if os(macOS)
            Color(nsColor: .textBackgroundColor)
            #else
            Color(uiColor: .systemBackground)
            #endif
        case .signalHeaderFill: Color.primary.opacity(0.055)
        case .signalHeaderText, .signalBodyText: .primary
        case .signalMutedText: dark ? Color(white: 0.81) : Color(white: 0.29)
        default: RadarColorHex.color(dark ? defaultHexDark : defaultHexLight)!
        }
    }
}

@MainActor
@Observable
final class RadarTableColorStore {
    @ObservationIgnored private let defaults: UserDefaults
    private var overrides: [RadarTableColorRole: String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var loaded: [RadarTableColorRole: String] = Dictionary(uniqueKeysWithValues: RadarTableColorRole.allCases.compactMap { role in
            guard let hex = defaults.string(forKey: role.key), RadarColorHex.color(hex) != nil else {
                return nil
            }
            return (role, hex)
        })
        for role in Self.tableSpecificRoles where loaded[role] == nil {
            guard let legacyRole = role.legacyRole, let color = loaded[legacyRole] else { continue }
            loaded[role] = color
            defaults.set(color, forKey: role.key)
        }
        overrides = loaded
    }

    func color(_ role: RadarTableColorRole, dark: Bool) -> Color {
        overrides[role].flatMap(RadarColorHex.color) ?? role.defaultColor(dark: dark)
    }

    func isCustomized(_ role: RadarTableColorRole) -> Bool {
        overrides[role] != nil
    }

    func hexValue(for role: RadarTableColorRole) -> String? {
        overrides[role]
    }

    func set(_ color: Color, for role: RadarTableColorRole) {
        guard let hex = RadarColorHex.hex(color) else { return }
        defaults.set(hex, forKey: role.key)
        overrides[role] = hex
    }

    func reset(_ role: RadarTableColorRole) {
        defaults.removeObject(forKey: role.key)
        overrides.removeValue(forKey: role)
    }

    func resetAll() {
        for role in RadarTableColorRole.allCases { reset(role) }
    }

    private static let tableSpecificRoles: [RadarTableColorRole] = [
        .signalTableFill, .signalHeaderFill, .signalHeaderText, .signalGrid, .signalBodyText, .signalMutedText, .signalRowFill,
        .signalActionAccent, .sourceTableFill, .sourceHeaderFill, .sourceHeaderText, .sourceGrid, .sourceBodyText, .sourceMutedText,
        .sourceRowFill, .sourceActionAccent
    ]
}

private extension RadarTableColorRole {
    var legacyRole: Self? {
        switch self {
        case .signalHeaderFill, .sourceHeaderFill: .headerFill
        case .signalHeaderText, .sourceHeaderText: .headerText
        case .signalGrid, .sourceGrid: .grid
        case .signalBodyText, .sourceBodyText: .bodyText
        case .signalMutedText, .sourceMutedText: .mutedText
        case .signalActionAccent, .sourceActionAccent: .actionAccent
        default: nil
        }
    }
}

enum RadarColorHex {
    static func color(_ hex: String) -> Color? {
        let digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }

    static func hex(_ color: Color) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        #if os(macOS)
        guard let native = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        native.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #else
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        #endif
        return String(format: "%02X%02X%02X", Int((red * 255).rounded()),
                      Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

@MainActor
struct RadarTextPalette {
    let dark: Bool
    var colors: RadarTableColorStore?

    private func color(_ role: RadarTableColorRole) -> Color {
        colors?.color(role, dark: dark) ?? role.defaultColor(dark: dark)
    }

    var secondary: Color { color(.signalMutedText) }
    var blue: Color { color(.signalActionAccent) }
    var price: Color { color(.price) }
    var rise: Color { color(.rise) }
    var fall: Color { color(.fall) }
    var orange: Color { color(.chartOrange) }
    var purple: Color { color(.chartPurple) }
}
