import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

public struct AppearancePreferences: Codable, Equatable, Sendable {
    public var mode: AppearanceMode = .system
    public var bodyFamily = ""
    public var headingFamily = ""
    public var textScale = 1.0
    public var accent: AppearanceColor?
    public var assessmentColors = true

    public init() {}

    public var scale: Double {
        textScale.isFinite ? min(1.35, max(0.90, textScale)) : 1
    }
}

public struct AppearanceColor: Codable, Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = Self.component(red)
        self.green = Self.component(green)
        self.blue = Self.component(blue)
    }

    public init(_ hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }

    private static func component(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    private var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public func contrast(with other: Self) -> Double {
        let first = luminance
        let second = other.luminance
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    public func mixed(with other: Self, fraction: Double) -> Self {
        let t = Self.component(fraction)
        return Self(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                    blue: blue + (other.blue - blue) * t)
    }

    public var contrastingText: Self {
        let white = Self(0xffffff)
        let black = Self(0x000000)
        return contrast(with: white) >= contrast(with: black) ? white : black
    }

    public func adjusted(for background: Self, minimumContrast: Double = 4.5) -> Self {
        if contrast(with: background) >= minimumContrast { return self }
        let limit = background.contrastingText
        var near = 0.0
        var far = 1.0
        for _ in 0..<12 {
            let middle = (near + far) / 2
            if mixed(with: limit, fraction: middle).contrast(with: background) >= minimumContrast {
                far = middle
            } else {
                near = middle
            }
        }
        return mixed(with: limit, fraction: far)
    }
}

public enum AssessmentPalette {
    public static func importanceStops(dark: Bool) -> [AppearanceColor] {
        let stops: [UInt32] = dark ? [0xa6c0d0, 0x7cb6ed, 0xc3a3f6] : [0x526576, 0x25639c, 0x673d9b]
        return stops.map(AppearanceColor.init)
    }

    public static func importance(_ score: Int, dark: Bool) -> AppearanceColor {
        let stops = importanceStops(dark: dark)
        let fraction = Double(min(100, max(0, score))) / 50
        if fraction <= 1 { return stops[0].mixed(with: stops[1], fraction: fraction) }
        return stops[1].mixed(with: stops[2], fraction: fraction - 1)
    }

    public static func scooping(_ level: ScoopLevel, dark: Bool) -> AppearanceColor {
        switch level {
        case .unclear: AppearanceColor(dark ? 0xb5c4ba : 0x4c5d54)
        case .low: AppearanceColor(dark ? 0x92cab5 : 0x316350)
        case .medium: AppearanceColor(dark ? 0xf0bb77 : 0x824a18)
        case .high: AppearanceColor(dark ? 0xf5a69c : 0x9b3632)
        }
    }
}
