import Foundation

public struct ReadingTopic: Codable, Equatable, Sendable {
    public var name: String
    public var strong: [String]
    public var related: [String]
    public var isMethod: Bool

    public init(name: String, strong: [String] = [], related: [String] = [], isMethod: Bool = false) {
        self.name = name
        self.strong = strong
        self.related = related
        self.isMethod = isMethod
    }
}

public struct ReadingBenchmark: Codable, Sendable {
    public let anchor: String
    public let signals: [String]
    public let methods: [String]
    public let priorityReason: String
    public let citationConnection: String
    public let citationExplanation: String

    public init(anchor: String, signals: [String], methods: [String], priorityReason: String,
                citationConnection: String, citationExplanation: String) {
        self.anchor = anchor
        self.signals = signals
        self.methods = methods
        self.priorityReason = priorityReason
        self.citationConnection = citationConnection
        self.citationExplanation = citationExplanation
    }
}

public struct ReadingDefaults: Codable, Sendable {
    public var categories: [String] = []
    public var topics: [ReadingTopic] = []
    public var preferredPrimaryCategory: String?
    public var benchmarkRules: [ReadingBenchmark] = []
    public var inspireAuthorID: Int?

    public init() {}
}

public enum ArxivCategory {
    public static func isValid(_ value: String) -> Bool {
        value.range(of: #"^[a-z][a-z-]*(?:\.[A-Za-z][A-Za-z-]*)?\z"#, options: .regularExpression) != nil
    }
}

public struct InspireAuthor: Equatable, Sendable {
    public let id: Int
    public var url: URL { URL(string: "https://inspirehep.net/authors/\(id)")! }

    public init?(id: Int) {
        guard id > 0 else { return nil }
        self.id = id
    }

    public init?(_ value: String) {
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let idText: String
        if Int(input) != nil {
            idText = input
        } else {
            guard let url = URL(string: input), url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "inspirehep.net", url.user == nil,
                  url.port == nil,
                  let match = groups(#"^/authors/([0-9]+)/?$"#, url.path).first else { return nil }
            idText = match[1]
        }
        guard !idText.isEmpty, idText.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(idText) else { return nil }
        self.init(id: id)
    }
}
