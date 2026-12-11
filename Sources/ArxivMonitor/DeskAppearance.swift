import AppKit
import MonitorCore
import SwiftUI

struct Desk {
    let preferences: AppearancePreferences
    let dark: Bool
    let sidebar: Color
    let sidebarText: Color
    let sidebarMuted: Color
    let sidebarAccent: Color
    let sidebarSelection: Color
    let accent: Color
    let accentLabel: Color
    let selection: Color
    private let bodyName: String?
    private let headingName: String?
    let abstractFontFamily: String
    let titleFontFamily: String

    private static let lightImportance = (0...100).map { AssessmentPalette.importance($0, dark: false).swiftUI }
    private static let darkImportance = (0...100).map { AssessmentPalette.importance($0, dark: true).swiftUI }

    init(preferences: AppearancePreferences = .init(), dark: Bool = false) {
        self.preferences = preferences
        self.dark = dark
        let paper = AppearanceColor(dark ? 0x262d27 : 0xfdfcf8)
        let canvas = AppearanceColor(dark ? 0x202520 : 0xf6f5ee)
        let sidebar = AppearanceColor(dark ? 0x182420 : 0xedeee6)
        let accent = preferences.accent ?? Self.defaultAccent(dark: dark)
        let mainAccent = accent.adjusted(for: paper, minimumContrast: 5.2)
        let sidebarSelection = sidebar.mixed(with: accent, fraction: dark ? 0.22 : 0.15)
        self.sidebar = sidebar.swiftUI
        sidebarText = AppearanceColor(dark ? 0xe9efe2 : 0x26372c).swiftUI
        sidebarMuted = AppearanceColor(dark ? 0xaab8a9 : 0x4f6355).swiftUI
        self.sidebarSelection = sidebarSelection.swiftUI
        sidebarAccent = accent.adjusted(for: sidebarSelection).swiftUI
        self.accent = mainAccent.swiftUI
        accentLabel = mainAccent.contrastingText.swiftUI
        selection = canvas.mixed(with: accent, fraction: dark ? 0.12 : 0.07).swiftUI
        let customBody = DeskFonts.regularFace(for: preferences.bodyFamily)
        bodyName = customBody ?? DeskFonts.arxivFace
        abstractFontFamily = customBody == nil ? DeskFonts.arxivFamily : preferences.bodyFamily
        let customHeading = DeskFonts.regularFace(for: preferences.headingFamily)
        headingName = customHeading ?? DeskFonts.arxivFace
        titleFontFamily = customHeading == nil ? DeskFonts.arxivFamily : preferences.headingFamily
    }

    static func defaultAccent(dark: Bool) -> AppearanceColor {
        MonitorEdition.defaultAccent ?? AppearanceColor(dark ? 0x9aca9f : 0x42664e)
    }

    var canvas: Color { color(0xf6f5ee, 0x202520) }
    var paper: Color { color(0xfdfcf8, 0x262d27) }
    var border: Color { color(0xe4e3d8, 0x39463c) }
    var ink: Color { color(0x1d2c24, 0xe9efe2) }
    var secondary: Color { color(0x506157, 0xaab8a9) }
    var ochre: Color { color(0x895721, 0xeabd77) }
    var red: Color { color(0x993c36, 0xf3a59a) }

    func importanceColor(_ score: Int) -> Color {
        guard preferences.assessmentColors else { return secondary }
        return (dark ? Self.darkImportance : Self.lightImportance)[min(100, max(0, score))]
    }

    var importanceRamp: [Color] {
        preferences.assessmentColors ? AssessmentPalette.importanceStops(dark: dark).map(\.swiftUI) : [secondary, secondary]
    }

    func scoopColor(_ level: ScoopLevel) -> Color {
        preferences.assessmentColors ? AssessmentPalette.scooping(level, dark: dark).swiftUI : secondary
    }

    func body(_ size: Double = 13, weight: Font.Weight = .regular) -> Font {
        font(bodyName, size: size, weight: weight, fallback: .default)
    }

    func heading(_ size: Double, weight: Font.Weight = .medium) -> Font {
        font(headingName, size: size, weight: weight, fallback: .default)
    }

    func metadata(_ size: Double, weight: Font.Weight = .regular) -> Font {
        font(nil, size: size, weight: weight, fallback: .monospaced)
    }

    private func font(_ face: String?, size: Double, weight: Font.Weight, fallback: Font.Design) -> Font {
        let points = size * preferences.scale
        if let face { return .custom(face, fixedSize: points).weight(weight) }
        return .system(size: points, weight: weight, design: fallback)
    }

    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        AppearanceColor(self.dark ? dark : light).swiftUI
    }
}

private enum DeskKey: EnvironmentKey {
    static let defaultValue = Desk()
}

extension EnvironmentValues {
    var desk: Desk {
        get { self[DeskKey.self] }
        set { self[DeskKey.self] = newValue }
    }
}

extension AppearanceColor {
    var swiftUI: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

enum DeskFonts {
    // The font stack used in arXiv's abstract-page stylesheet.
    static let arxivFamily = ["Lucida Grande", "Helvetica", "Arial"].first { regularFace(for: $0) != nil } ?? "Helvetica"
    static let arxivFace = regularFace(for: arxivFamily)

    static let families = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    static func regularFace(for family: String) -> String? {
        guard !family.isEmpty else { return nil }
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13)?.fontName
    }
}

extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct DeskScope: ViewModifier {
    let settings: AppearancePreferences
    @Environment(\.colorScheme) private var systemScheme

    func body(content: Content) -> some View {
        let desk = Desk(preferences: settings, dark: (settings.mode.colorScheme ?? systemScheme) == .dark)
        content
            .environment(\.desk, desk)
            .font(desk.body())
            .tint(desk.accent)
            .preferredColorScheme(settings.mode.colorScheme)
    }
}

extension View {
    func monitorAppearance(_ settings: AppearancePreferences) -> some View {
        modifier(DeskScope(settings: settings))
    }
}
