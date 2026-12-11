import Foundation

public struct ArxivID: Equatable, Sendable {
    public let base: String
    public let version: Int?
    public var value: String { base + (version.map { "v\($0)" } ?? "") }

    public init?(_ input: String) {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: value), let host = url.host, url.scheme != nil {
            guard ["arxiv.org", "www.arxiv.org", "export.arxiv.org"].contains(host.lowercased()),
                  ["/abs/", "/pdf/", "/html/"].contains(where: { url.path.hasPrefix($0) }) else { return nil }
            value = url.path.split(separator: "/").dropFirst().joined(separator: "/")
        }
        if value.lowercased().hasPrefix("arxiv:") { value = String(value.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        if value.hasSuffix(".pdf") { value = String(value.dropLast(4)) }
        guard let match = groups(#"^([0-9]{4}\.[0-9]{4,5}|[a-z][a-z.-]*/[0-9]{7})(?:v([1-9][0-9]*))?$"#, value).first else { return nil }
        base = match[1]
        version = Int(match[2])
    }
}

public enum EntryKind: String, Codable, Sendable {
    case new = "New", crossList = "Cross-list", revision = "Revision", catchUp = "Catch-up", search = "Search"
}

public struct Paper: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var version: Int?
    public var title: String
    public var authors: [String]
    public var abstract: String
    public var categories: [String]
    public var comments: String
    public var announcement: String?
    public var published: String?
    public var kind: EntryKind

    public init(id: String, version: Int? = nil, title: String, authors: [String] = [], abstract: String = "",
                categories: [String] = [], comments: String = "", announcement: String? = nil,
                published: String? = nil, kind: EntryKind = .search) {
        self.id = id
        self.version = version
        self.title = title
        self.authors = authors
        self.abstract = abstract
        self.categories = categories
        self.comments = comments
        self.announcement = announcement
        self.published = published
        self.kind = kind
    }

    public var versionedID: String { id + (version.map { "v\($0)" } ?? "") }
    public var abstractURL: URL { URL(string: "https://arxiv.org/abs/\(versionedID)")! }
    public var pdfURL: URL { URL(string: "https://arxiv.org/pdf/\(versionedID)")! }
    public var date: String { announcement ?? published ?? "" }
    public var evidenceKey: String {
        if let version { return "\(id)v\(version)" }
        return "\(id)@\(announcement ?? "unknown")"
    }

    public func merging(_ other: Paper) -> Paper {
        let advancesListing = other.announcement.map { incoming in
            guard let announcement else { return true }
            return incoming > announcement || (incoming == announcement && other.kind.precedence > kind.precedence)
        } ?? false
        let listing = advancesListing ? other : self
        let unversionedRevision = advancesListing && other.kind == .revision &&
            other.version == nil && other.announcement != announcement
        let olderListing = other.announcement.map { incoming in
            announcement.map { incoming < $0 } ?? false
        } ?? false
        let rich: Paper
        if unversionedRevision {
            rich = other
        } else if olderListing || ((other.version ?? 0) < (version ?? 0) && !abstract.isEmpty) {
            rich = self
        } else if !other.abstract.isEmpty || abstract.isEmpty {
            rich = other
        } else {
            rich = self
        }
        let newest = olderListing ? version : [version, other.version].compactMap { $0 }.max()
        return Paper(id: id, version: unversionedRevision ? nil : newest, title: rich.title,
                     authors: rich.authors.isEmpty ? listing.authors : rich.authors,
                     abstract: rich.abstract, categories: rich.categories.isEmpty ? listing.categories : rich.categories,
                     comments: rich.comments.isEmpty ? listing.comments : rich.comments,
                     announcement: listing.announcement, published: published ?? other.published, kind: listing.kind)
    }
}

private extension EntryKind {
    var precedence: Int {
        switch self {
        case .revision: 4
        case .new: 3
        case .crossList: 2
        case .catchUp: 1
        case .search: 0
        }
    }
}

public struct PaperList: Identifiable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var papers: Set<String> = []
    public init(name: String) { self.name = name }
}

public enum Feedback: String, CaseIterable, Codable, Sendable {
    case useful = "Useful", offTopic = "Off topic"
}

public struct ResearchProject: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var title = ""
    public var outcome = ""
    public var system = ""
    public var mechanism = ""
    public var deliverable = ""
    public init() {}
}

public enum ScoopLevel: String, CaseIterable, Codable, Sendable {
    case low = "Low", medium = "Medium", high = "High", unclear = "Unclear"
}

public struct ScoopReview: Codable, Sendable {
    public var project: String
    public var level: ScoopLevel
    public var overlap: String
    public var difference: String
    public var nextStep: String
    public var confidence: String
    public init(project: String, level: ScoopLevel, overlap: String, difference: String, nextStep: String, confidence: String) {
        self.project = project
        self.level = level
        self.overlap = overlap
        self.difference = difference
        self.nextStep = nextStep
        self.confidence = confidence
    }
}

public enum CitationLevel: String, Codable, Sendable {
    case alreadyCites = "Already cites"
    case strong = "Strong case"
    case possible = "Possible useful citation"
    case none = "No specific case"
    case unverified = "Unverified"

    public var priority: Int {
        switch self {
        case .strong: 4
        case .possible: 3
        case .unverified: 2
        case .alreadyCites: 1
        case .none: 0
        }
    }
}

public struct CitationReview: Codable, Sendable {
    public var workID: Int
    public var passage: String
    public var priorResult: String
    public init(workID: Int, passage: String, priorResult: String) {
        self.workID = workID
        self.passage = passage
        self.priorResult = priorResult
    }
}

public struct LocalAnalysis: Codable, Sendable {
    public let result: String
    public let relevance: String
}

public struct PrivateProfile: Codable, Equatable, Sendable {
    public var projects: [ResearchProject] = []
    public var overview: String = ""
    public var overviewName: String = ""
    public var overviewPath: String?
    public var overviewNeedsReview: Bool?
    public init() {}
}

public struct Library: Codable, Sendable {
    public var papers: [String: Paper] = [:]
    public var lists = [PaperList(name: "To Read")]
    public var seen: Set<String> = []
    public var feedback: [String: Feedback] = [:]
    public var offlineFiles: [String: [String]] = [:]
    public var categoryDates: [String: String] = [:]
    public var recentDaysByCategory: [String: Set<String>]?
    public var recentAnchors: [String: String]?
    public var bibTeX: [String: BibTeXEntry]?
    public var lastRefresh: Date?
    public var lastProfileSync: Date?
    public var publications: [Publication] = []
    public var selectedCategories: [String]?
    public var readingTopics: [ReadingTopic]?
    public var inspireAuthorSelection: String?

    public func categories(using defaults: ReadingDefaults) -> [String] { selectedCategories ?? defaults.categories }

    public func topics(using defaults: ReadingDefaults) -> [ReadingTopic] { readingTopics ?? defaults.topics }

    public func inspireAuthor(using defaults: ReadingDefaults) -> InspireAuthor? {
        if let inspireAuthorSelection { return InspireAuthor(inspireAuthorSelection) }
        return defaults.inspireAuthorID.flatMap(InspireAuthor.init(id:))
    }
    public var referenceChecks: [String: Bibliography] = [:]
    public var citationReviews: [String: CitationReview] = [:]
    public var scoopReviews: [String: ScoopReview] = [:]
    public var analyses: [String: LocalAnalysis] = [:]
    public var profile = PrivateProfile()
    public var offlineDirectory: String?
    public var ollamaModel = ""
    public var autoRefresh = true
    public init() {}

    @discardableResult
    public mutating func merge(_ items: [Paper]) -> Set<String> {
        var changed: Set<String> = []
        for paper in items {
            let previous = papers[paper.id]
            let merged = previous?.merging(paper) ?? paper
            guard merged != previous else { continue }
            papers[paper.id] = merged
            changed.insert(paper.id)
        }
        return changed
    }
}

private let expressions: NSCache<NSString, NSRegularExpression> = {
    let cache = NSCache<NSString, NSRegularExpression>()
    cache.countLimit = 64
    return cache
}()

public func groups(_ pattern: String, _ text: String) -> [[String]] {
    let key = pattern as NSString
    let regex: NSRegularExpression
    if let cached = expressions.object(forKey: key) {
        regex = cached
    } else {
        guard let compiled = try? NSRegularExpression(pattern: pattern) else { return [] }
        expressions.setObject(compiled, forKey: key)
        regex = compiled
    }
    let source = text as NSString
    return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
        (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
    }
}

public func collapse(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
