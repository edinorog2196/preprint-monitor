import AppKit
import MonitorCore
import SwiftUI

struct AppearanceSettings: View {
    @Binding var appearance: AppearancePreferences
    @Environment(\.desk) private var desk

    private var accent: Binding<Color> {
        Binding(
            get: { (appearance.accent ?? Desk.defaultAccent(dark: desk.dark)).swiftUI },
            set: {
                guard let rgb = NSColor($0).usingColorSpace(.sRGB) else { return }
                appearance.accent = AppearanceColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            }
        )
    }

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Appearance", selection: $appearance.mode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.pickerStyle(.segmented)
                HStack {
                    ColorPicker("Accent color", selection: accent, supportsOpacity: false)
                    Button("Use Default") { appearance.accent = nil }.disabled(appearance.accent == nil)
                }
            }
            Section("Typography") {
                fontPicker("Reading font", selection: $appearance.bodyFamily)
                fontPicker("Heading font", selection: $appearance.headingFamily)
                HStack {
                    Slider(value: $appearance.textScale, in: 0.90...1.35, step: 0.05) { Text("Text size") }
                    Text(appearance.scale, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(minWidth: 42, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Measuring seasonal change in a simulated coastline")
                        .font(desk.heading(17, weight: .semibold))
                    Text("Use the reading font for abstracts, authors, and review notes.")
                        .font(desk.body()).foregroundStyle(desk.secondary)
                }
                .foregroundStyle(desk.ink)
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(desk.selection, in: RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(desk.accent).frame(width: 3).padding(.vertical, 7)
                }
                .accessibilityLabel("Typography preview")
            }
            Section("Assessments") {
                Toggle("Color importance and scooping indicators", isOn: $appearance.assessmentColors)
                LabeledContent("Reading importance") {
                    HStack(spacing: 9) {
                        ForEach([20, 55, 90], id: \.self) { score in ImportanceMark(score: score) }
                    }
                }
                LabeledContent("Scooping") {
                    HStack(spacing: 4) {
                        ForEach([ScoopLevel.low, .medium, .high, .unclear], id: \.self) { ScoopBadge(level: $0) }
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private func fontPicker(_ label: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("arXiv Default (\(DeskFonts.arxivFamily))").tag("")
            let selected = selection.wrappedValue
            if !selected.isEmpty, !DeskFonts.families.contains(selected) {
                Text("\(selected) (unavailable)").tag(selected)
            }
            ForEach(DeskFonts.families, id: \.self) { family in Text(family).tag(family) }
        }
        .pickerStyle(.menu)
    }
}

struct ImportanceMark: View {
    let score: Int
    var expanded = false
    @Environment(\.desk) private var desk

    var body: some View {
        let width: CGFloat = expanded ? 65 : 24
        let points = min(100, max(0, score))
        let filled = CGFloat(points) / 100 * width
        HStack(spacing: 5) {
            Capsule()
                .fill(desk.secondary.opacity(0.23))
                .overlay(alignment: .leading) {
                    LinearGradient(colors: desk.importanceRamp, startPoint: .leading, endPoint: .trailing)
                        .clipShape(Capsule())
                        .mask(alignment: .leading) { Rectangle().frame(width: filled) }
                }
                .frame(width: width, height: expanded ? 5 : 3)
                .accessibilityHidden(true)
            Text(expanded ? "\(points)/100" : String(points))
                .font(desk.metadata(expanded ? 12 : 10, weight: .bold))
                .foregroundStyle(desk.importanceColor(points))
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading importance \(points) out of 100")
    }
}

struct ScoopBadge: View {
    let level: ScoopLevel
    var labeled = false
    @Environment(\.desk) private var desk

    private var steps: Int {
        switch level {
        case .unclear: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        }
    }

    var body: some View {
        let color = desk.scoopColor(level)
        HStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(Array([ScoopLevel.low, .medium, .high].enumerated()), id: \.offset) { step, band in
                    Capsule()
                        .fill(step < steps ? desk.scoopColor(band) : desk.secondary.opacity(0.25))
                        .frame(width: 2.5, height: CGFloat(4 + step * 2))
                }
            }.accessibilityHidden(true)
            Text(labeled ? "Scoop · " + level.rawValue : level.rawValue)
                .font(desk.metadata(10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(color.opacity(0.09), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scooping \(level.rawValue)")
    }
}
