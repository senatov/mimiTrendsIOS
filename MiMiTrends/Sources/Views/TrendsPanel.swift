import SwiftUI

enum TrendsColors {
    static let ink = Color("Ink")
    static let supportingInk = Color("SupportingInk")

    static var canvas: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }

    static var surface: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }
}

struct TrendsPanel: ViewModifier {
    @Environment(RadarTableColorStore.self) private var colors: RadarTableColorStore?
    @Environment(\.pixelLength) private var pixel
    @Environment(\.colorScheme) private var colorScheme
    private var border: Color {
        colors?.color(.panelBorder, dark: colorScheme == .dark)
            ?? RadarTableColorRole.panelBorder.defaultColor(dark: colorScheme == .dark)
    }
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(11)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(TrendsColors.surface)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.20 : 0.075), radius: 6, y: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(border, lineWidth: contrast == .increased ? 2 * pixel : pixel)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func trendsPanel() -> some View {
        modifier(TrendsPanel())
    }
}
