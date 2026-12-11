import Foundation

public enum Relevance: String, CaseIterable, Sendable {
    case direct = "Direct"
    case method = "Method"
    case adjacent = "Adjacent"
    case other = "Other"
    case pending = "Title only"
}

public struct Ranking: Sendable {
    public let score: Int
    public let relevance: Relevance
    public let topic: String
    public let evidence: [String]
    public let feedbackAdjustment: Int
    public let projectAdjustment: Int
    public let priorityReason: String?

    fileprivate static let highPriorityFloor = 80
    public var isHighPriority: Bool { score >= Self.highPriorityFloor }
}

private struct Topic: Sendable {
    let name: String
    let strong: [ScreeningTerm]
    let related: [ScreeningTerm]
    let isMethod: Bool

    init(_ topic: ReadingTopic) {
        name = topic.name
        strong = topic.strong.map(ScreeningTerm.init)
        related = topic.related.map(ScreeningTerm.init)
        isMethod = topic.isMethod
    }
}

public func normalized(_ text: String) -> String {
    let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        .lowercased()
    let tokens = folded.split { !$0.isLetter && !$0.isNumber }
    return tokens.map { token -> Substring in
        switch token {
        case "α": "alpha"
        case "lyα", "lyalpha": "lyman alpha"
        default: token
        }
    }.joined(separator: " ")
}

func containsTerm(_ normalizedText: String, _ normalizedTerm: String) -> Bool {
    guard !normalizedTerm.isEmpty else { return false }
    if normalizedText.contains(" " + normalizedTerm + " ") { return true }
    guard normalizedTerm.count >= 4, !normalizedTerm.hasSuffix("s") else { return false }
    return normalizedText.contains(" " + normalizedTerm + "s ") ||
        (normalizedTerm.hasSuffix("y") && normalizedText.contains(" " + normalizedTerm.dropLast() + "ies "))
}

struct ScreeningTerm: Sendable {
    let label: String
    let words: [String]
    let alternateLast: [String]

    init(_ label: String) {
        self.label = label
        let normalizedLabel = normalized(label)
        words = normalizedLabel.split(separator: " ").map(String.init)
        if let last = words.last, normalizedLabel.count >= 4, !normalizedLabel.hasSuffix("s") {
            alternateLast = [last + "s"] + (last.hasSuffix("y") ? [String(last.dropLast()) + "ies"] : [])
        } else {
            alternateLast = []
        }
    }
}

struct TextIndex: Sendable {
    let words: [String]
    private let positions: [String: [Int]]

    init(_ text: String) {
        self.init(words: normalized(text).split(separator: " ").map(String.init))
    }

    init(words: [String]) {
        self.words = words
        var positions: [String: [Int]] = [:]
        for (index, word) in words.enumerated() {
            positions[word, default: []].append(index)
        }
        self.positions = positions
    }

    func contains(_ term: ScreeningTerm) -> Bool {
        guard let first = term.words.first else { return false }
        let length = term.words.count
        if length == 1 {
            if positions[first] != nil { return true }
            return term.alternateLast.contains { positions[$0] != nil }
        }
        guard let starts = positions[first] else { return false }
        for start in starts where start + length <= words.count {
            let end = length - 1
            guard words[start + end] == term.words[end] || term.alternateLast.contains(words[start + end]) else { continue }
            if (1..<end).allSatisfy({ words[start + $0] == term.words[$0] }) { return true }
        }
        return false
    }
}

struct BenchmarkMatcher: Sendable {
    let rule: ReadingBenchmark
    private let anchor: ScreeningTerm
    private let signals: [ScreeningTerm]
    private let methods: [ScreeningTerm]

    init(_ rule: ReadingBenchmark) {
        self.rule = rule
        anchor = ScreeningTerm(rule.anchor)
        signals = rule.signals.map(ScreeningTerm.init)
        methods = rule.methods.map(ScreeningTerm.init)
    }

    func matchesSubject(_ contains: (ScreeningTerm) -> Bool) -> Bool {
        contains(anchor) && signals.contains(where: contains)
    }

    func matchesInference(_ contains: (ScreeningTerm) -> Bool) -> Bool {
        matchesSubject(contains) && methods.lazy.filter(contains).prefix(2).count == 2
    }
}

private func words(_ text: String) -> Set<String> {
    let stop: Set<String> = ["using", "these", "there", "their", "which", "through", "results", "provide",
                            "show", "paper", "study", "investigate", "present", "between", "from",
                            "based", "find", "within", "different", "model", "models", "both", "such",
                            "with", "that", "this", "than", "have", "been", "also", "however"]
    return Set(normalized(text).split(separator: " ").map(String.init).filter {
        $0.count >= 4 && !stop.contains($0) && $0.contains(where: \.isLetter)
    })
}

public struct ReadingRanker: Sendable {
    private let weights: [String: Double]
    private let topics: [Topic]
    private let preferredPrimaryCategory: String?
    private let benchmarks: [BenchmarkMatcher]

    public init(papers: [String: Paper], feedback: [String: Feedback], topics: [ReadingTopic] = [],
                preferredPrimaryCategory: String? = nil, benchmarkRules: [ReadingBenchmark] = []) {
        self.topics = topics.map(Topic.init)
        self.preferredPrimaryCategory = preferredPrimaryCategory
        benchmarks = benchmarkRules.map(BenchmarkMatcher.init)
        let classes = Feedback.allCases.map { label in
            feedback.compactMap { id, vote in vote == label ? papers[id] : nil }
        }
        guard classes.allSatisfy({ $0.count >= 3 }) else { weights = [:]; return }
        var counts: [String: [Int]] = [:]
        for (index, examples) in classes.enumerated() {
            for paper in examples {
                for token in words(paper.title + " " + paper.abstract) {
                    var pair = counts[token] ?? [0, 0]
                    pair[index] += 1
                    counts[token] = pair
                }
            }
        }
        weights = counts.compactMapValues { count in
            guard count[0] + count[1] >= 2 else { return nil }
            return Double(count[0]) / Double(classes[0].count + 2)
                - Double(count[1]) / Double(classes[1].count + 2)
        }
    }

    public func evaluate(_ paper: Paper, projectMatch: ScoopAssessment? = nil) -> Ranking {
        evaluate(paper, title: TextIndex(paper.title), abstract: TextIndex(paper.abstract), projectMatch: projectMatch)
    }

    func evaluate(_ paper: Paper, title: TextIndex, abstract: TextIndex, projectMatch: ScoopAssessment?) -> Ranking {
        let matches = topics.map { topic in
            let titleStrong = topic.strong.filter(title.contains)
            let titleAdjacent = topic.related.filter(title.contains)
            let strong = topic.strong.filter { title.contains($0) || abstract.contains($0) }
            let adjacent = topic.related.filter { title.contains($0) || abstract.contains($0) }
            let points = min(66, strong.count * 18) + min(24, adjacent.count * 5)
                + min(14, (titleStrong.count + titleAdjacent.count) * 7)
            return (topic: topic, strong: strong, adjacent: adjacent, points: points)
        }
        let best = matches.max { $0.points < $1.points }
        let primary = preferredPrimaryCategory.map { paper.categories.first == $0 ? 4 : 0 } ?? 0
        let evidence = ((best?.strong ?? []) + (best?.adjacent ?? [])).map(\.label)
        let voteAdjustment: Int
        if weights.isEmpty {
            voteAdjustment = 0
        } else {
            let tokens = words(paper.title + " " + paper.abstract)
            let sum = tokens.sorted().reduce(0.0) { $0 + (weights[$1] ?? 0) }
            voteAdjustment = Int((7 * sum / max(1, sqrt(Double(tokens.count)))).rounded()).clamped(to: -12...12)
        }
        let projectAdjustment = projectMatch?.level == .medium ? 12 : 0
        let relevance: Relevance
        if let best, !best.strong.isEmpty { relevance = best.topic.isMethod ? .method : .direct }
        else if (best?.points ?? 0) >= 5 || projectAdjustment > 0 { relevance = .adjacent }
        else { relevance = paper.abstract.isEmpty ? .pending : .other }
        let benchmark = benchmarks.first { benchmark in
            benchmark.matchesInference { title.contains($0) || abstract.contains($0) }
        }
        let baseline = (best?.points ?? 0) + primary + projectAdjustment
        let priority = benchmark == nil ? baseline : max(Ranking.highPriorityFloor, baseline)
        return Ranking(score: (priority + voteAdjustment).clamped(to: 0...100),
                       relevance: relevance, topic: evidence.isEmpty ? "General" : best?.topic.name ?? "General",
                       evidence: evidence, feedbackAdjustment: voteAdjustment, projectAdjustment: projectAdjustment,
                       priorityReason: benchmark?.rule.priorityReason)
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

public struct ScoopAssessment: Sendable {
    public let level: ScoopLevel
    public let project: ResearchProject?
    public let matchingFacets: [String]
    public let evidence: [String]
    public let confidence: String
    public let explanation: String
}

public func assessScoop(_ paper: Paper, projects: [ResearchProject]) -> ScoopAssessment {
    ScoopIndex(projects: projects).assess(paper, body: TextIndex(paper.title + " " + paper.abstract))
}

private struct ScoopIndex: Sendable {
    private let projects: [(project: ResearchProject, facets: [(name: String, terms: [ScreeningTerm])])]

    init(projects: [ResearchProject]) {
        self.projects = projects.map { project in
            let labels = [("System", project.system), ("Mechanism", project.mechanism), ("Deliverable", project.deliverable)]
            return (project, labels.map { name, terms in
                (name, terms.split(separator: ";").map { ScreeningTerm(collapse(String($0))) })
            })
        }
    }

    func assess(_ paper: Paper, body: TextIndex) -> ScoopAssessment {
        guard !projects.isEmpty, !paper.abstract.isEmpty else {
            return ScoopAssessment(level: .unclear, project: nil, matchingFacets: [], evidence: [], confidence: "Unclear",
                                   explanation: projects.isEmpty ? "Add a private research project in Settings." : "Load the abstract to screen for overlap.")
        }
        let results = projects.map { project in
            let matched = project.facets.compactMap { name, terms -> (String, [String])? in
                let found = terms.filter(body.contains).map(\.label)
                return found.isEmpty ? nil : (name, found)
            }
            return (project.project, matched)
        }
        let best = results.max { $0.1.count < $1.1.count }!
        guard !best.1.isEmpty else {
            return ScoopAssessment(level: .low, project: nil, matchingFacets: [], evidence: [], confidence: "Low · abstract screen",
                                   explanation: "No project-specific terms matched in the title or abstract.")
        }
        let names = best.1.map(\.0)
        let evidence = best.1.flatMap(\.1)
        let outcomeMatch = names.contains("Deliverable") && names.count >= 2
        let explanation = outcomeMatch
            ? "Potential result-level overlap. Inspect the PDF to compare the deliverable, assumptions, and remaining novelty."
            : "Some project terms matched. Inspect the planned deliverable and look for a concrete shared result."
        return ScoopAssessment(level: outcomeMatch ? .medium : .low, project: best.0,
                               matchingFacets: names, evidence: evidence, confidence: "Low · abstract screen", explanation: explanation)
    }
}

public struct ScreeningIndex: Sendable {
    private let ranker: ReadingRanker
    private let citations: CitationIndex
    private let scoops: ScoopIndex

    public init(library: Library, defaults: ReadingDefaults = .init()) {
        ranker = ReadingRanker(papers: library.papers, feedback: library.feedback, topics: library.topics(using: defaults),
                               preferredPrimaryCategory: defaults.preferredPrimaryCategory, benchmarkRules: defaults.benchmarkRules)
        citations = CitationIndex(publications: library.publications, benchmarkRules: defaults.benchmarkRules)
        scoops = ScoopIndex(projects: library.profile.projects)
    }

    public func evaluate(_ paper: Paper, bibliography: Bibliography?, review: CitationReview?)
        -> (rank: Ranking, citation: CitationAssessment, scoop: ScoopAssessment) {
        let title = TextIndex(paper.title)
        let abstract = TextIndex(paper.abstract)
        let body = TextIndex(words: title.words + abstract.words)
        let scoop = scoops.assess(paper, body: body)
        return (ranker.evaluate(paper, title: title, abstract: abstract, projectMatch: scoop),
                citations.assess(paper, bibliography: bibliography, review: review, body: body), scoop)
    }
}
