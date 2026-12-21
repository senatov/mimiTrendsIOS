import Observation
import SwiftUI

@MainActor
@Observable
final class RadarTableTypographyStore {
    static let defaultFontName = "System"
    static let defaultSize: Double = 12

    var fontName: String {
        didSet { defaults.set(fontName, forKey: Self.fontNameKey) }
    }

    var size: Double {
        didSet { defaults.set(size, forKey: Self.fontSizeKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        fontName = defaults.string(forKey: Self.fontNameKey) ?? Self.defaultFontName
        let storedSize = defaults.double(forKey: Self.fontSizeKey)
        size = storedSize == 0 ? Self.defaultSize : min(20, max(10, storedSize))
    }

    private var usesSystemDefaults: Bool {
        fontName == Self.defaultFontName && size == Self.defaultSize
    }

    var signalFont: Font { usesSystemDefaults ? .body : font }

    var signalSize: Double {
        guard usesSystemDefaults else { return size }
        #if os(macOS)
        return NSFont.preferredFont(forTextStyle: .body).pointSize
        #else
        return UIFont.preferredFont(forTextStyle: .body).pointSize
        #endif
    }

    var font: Font {
        font(size: size)
    }

    func font(size requestedSize: Double) -> Font {
        let name = fontName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.caseInsensitiveCompare(Self.defaultFontName) == .orderedSame
            ? .system(size: requestedSize)
            : .custom(name, size: requestedSize, relativeTo: .body)
    }

    func reset() {
        fontName = Self.defaultFontName
        size = Self.defaultSize
        defaults.removeObject(forKey: Self.fontNameKey)
        defaults.removeObject(forKey: Self.fontSizeKey)
    }

    private static let fontNameKey = "radar.table.font.name.v1"
    private static let fontSizeKey = "radar.table.font.size.v1"
}
