import SwiftUI

struct PaperTitle: View {
    let text: String
    let size: Double
    var weight: Font.Weight = .medium
    var typesetMath = false
    @Environment(\.desk) private var desk

    var body: some View {
        Group {
            if typesetMath && Self.math.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                AbstractText(text: text, titleSize: size)
                    .accessibilityLabel(Self.inline(text).characters.map(String.init).joined())
            } else {
                Text(Self.inline(text)).font(desk.heading(size, weight: weight))
                    .foregroundStyle(desk.ink)
            }
        }
    }

    private static let math = try! NSRegularExpression(
        pattern: #"(?<!\\)(?:\$\$([^$]+)\$\$|\$(?![\s$])([^$]+?)(?<![\s\\])\$(?![\d$])|\\\((.+?)\\\)|\\\[(.+?)\\\])"#)
    private static let command = try! NSRegularExpression(pattern: #"\\([A-Za-z]+)"#)
    private static let symbols = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "eta": "η",
        "theta": "θ", "lambda": "λ", "mu": "μ", "nu": "ν", "pi": "π", "rho": "ρ",
        "sigma": "σ", "tau": "τ", "phi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Lambda": "Λ", "Sigma": "Σ", "Omega": "Ω",
        "times": "×", "pm": "±", "infty": "∞", "leq": "≤", "geq": "≥", "rightarrow": "→"
    ]

    private static func inline(_ text: String) -> AttributedString {
        guard text.utf8.contains(where: { [36, 42, 60, 91, 92, 95, 96, 126].contains($0) }) else {
            return AttributedString(text)
        }
        // The scrollable list uses native text. The detail pane typesets complete equations offline.
        let source = replace(text, using: math) { tex, match in
            let subexpression = (1..<match.numberOfRanges).compactMap {
                Range(match.range(at: $0), in: tex).map { String(tex[$0]) }
            }.first ?? ""
            let readable = replace(subexpression, using: command) { input, command in
                let name = Range(command.range(at: 1), in: input).map { String(input[$0]) } ?? ""
                return symbols[name] ?? "\\" + name
            }
            return readable.reduce(into: "") { result, character in
                if "\\`*_[]~<>".contains(character) { result.append("\\") }
                result.append(character)
            }
        }
        var result = (try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
        // Titles in lists select the paper row. Strip link actions and retain the displayed label.
        for run in result.runs where run.link != nil { result[run.range].link = nil }
        return result
    }

    private static func replace(_ source: String, using pattern: NSRegularExpression,
                                replacement: (String, NSTextCheckingResult) -> String) -> String {
        let result = NSMutableString(string: source)
        for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)).reversed() {
            result.replaceCharacters(in: match.range, with: replacement(source, match))
        }
        return result as String
    }
}
