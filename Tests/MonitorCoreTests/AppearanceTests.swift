import Foundation
import Testing
@testable import MonitorCore

struct AppearanceTests {
    @Test func appearancePreferencesRoundTripAndConstrainScale() throws {
        var settings = AppearancePreferences()
        #expect(settings.mode == .system)
        #expect(settings.assessmentColors)
        settings.mode = .dark
        settings.bodyFamily = "Georgia"
        settings.headingFamily = "Helvetica Neue"
        settings.accent = AppearanceColor(0x586bd0)
        settings.textScale = 1.20
        settings.assessmentColors = false

        let restored = try JSONDecoder().decode(AppearancePreferences.self, from: JSONEncoder().encode(settings))
        #expect(restored == settings)
        settings.textScale = 5
        #expect(settings.scale == 1.35)
        settings.textScale = .nan
        #expect(settings.scale == 1)
    }

    @Test func selectedAccentsRemainLegibleOnLightAndDarkSurfaces() {
        for background in [AppearanceColor(0xfdfcf8), AppearanceColor(0x262d27)] {
            for color in [0xffffff, 0x000000, 0xffff00, 0x0d200d, 0xff00a3, 0x429cf0] as [UInt32] {
                let accent = AppearanceColor(color).adjusted(for: background, minimumContrast: 5.2)
                #expect(accent.contrast(with: background) >= 5.2)
                #expect(accent.contrastingText.contrast(with: accent) >= 4.5)
            }
        }
    }

    @Test func assessmentColorsRetainContrastInBothModes() {
        for dark in [false, true] {
            let paper = AppearanceColor(dark ? 0x262d27 : 0xfdfcf8)
            let canvas = AppearanceColor(dark ? 0x202520 : 0xf6f5ee)
            let selected = canvas.mixed(with: AppearanceColor(dark ? 0xffffff : 0x000000), fraction: dark ? 0.12 : 0.07)
            for score in 0...100 {
                let color = AssessmentPalette.importance(score, dark: dark)
                #expect(color.contrast(with: paper) >= 4.5)
                #expect(color.contrast(with: canvas) >= 4.5)
                #expect(color.contrast(with: selected) >= 4.5)
            }
            for level in ScoopLevel.allCases {
                let color = AssessmentPalette.scooping(level, dark: dark)
                for surface in [paper, canvas, selected] {
                    let pill = surface.mixed(with: color, fraction: 0.09)
                    #expect(color.contrast(with: pill) >= 4.5)
                }
            }
            #expect(AssessmentPalette.importance(-1, dark: dark) == AssessmentPalette.importance(0, dark: dark))
            #expect(AssessmentPalette.importance(101, dark: dark) == AssessmentPalette.importance(100, dark: dark))
            #expect(AssessmentPalette.importance(20, dark: dark) != AssessmentPalette.importance(80, dark: dark))
        }
    }
}
