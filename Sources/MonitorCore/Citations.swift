import Foundation

public struct Publication: Identifiable, Codable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let arxiv: [String]
    public let dois: [String]
    public let summary: String
    public let date: String?
    public var url: URL { URL(string: "https://inspirehep.net/literature/\(id)")! }

    public init(id: Int, title: String, arxiv: [String], dois: [String], summary: String, date: String?) {
        self.id = id
        self.title = title
        self.arxiv = arxiv
        self.dois = dois
        self.summary = summary
        self.date = date
    }
}

public struct Reference: Codable, Sendable {
    public var recordID: Int?
    public var arxiv: String?
    public var dois: [String] = []
    public var raw: String = ""
    public init(recordID: Int? = nil, arxiv: String? = nil, dois: [String] = [], raw: String = "") {
        self.recordID = recordID
        self.arxiv = arxiv
        self.dois = dois
        self.raw = raw
    }
}

public struct Bibliography: Codable, Sendable {
    public var checkedAt = Date()
    public var inspireRecord: Int?
    public var citationCount: Int?
    public var references: [Reference] = []
    public var pdfText: String?
    public var note: String?
    public init() {}
}

public struct CitationAssessment: Sendable {
    public let level: CitationLevel
    public let publications: [Publication]
    public let terms: [String]
    public let explanation: String
}

public struct CitationIndex: Sendable {
    private struct Entry: Sendable {
        let publication: Publication
        let phrases: [ScreeningTerm]
        let benchmarkIndices: Set<Int>
    }
    private let entries: [Entry]
    private let benchmarks: [BenchmarkMatcher]

    public init(publications: [Publication], benchmarkRules: [ReadingBenchmark] = []) {
        let benchmarks = benchmarkRules.map(BenchmarkMatcher.init)
        self.benchmarks = benchmarks
        entries = publications.map { work in
            let keywords = normalized(work.title).split(separator: " ").map(String.init)
            let generic: Set<String> = ["dark matter", "black holes", "in the", "in a", "of the",
                                        "with a", "and the", "from the", "dark matter and", "to the"]
            var phrases: Set<String> = []
            for length in 2...4 where keywords.count >= length {
                for start in 0...(keywords.count - length) {
                    let piece = keywords[start..<(start + length)].joined(separator: " ")
                    if piece.count >= 8 && !generic.contains(piece) { phrases.insert(piece) }
                }
            }
            let publishedResult = TextIndex(work.title + " " + ArxivListing.plainText(work.summary))
            let indices = benchmarks.indices.filter { benchmarks[$0].matchesSubject(publishedResult.contains) }
            return Entry(publication: work, phrases: phrases.sorted().map(ScreeningTerm.init), benchmarkIndices: Set(indices))
        }
    }

    public func assess(_ paper: Paper, bibliography: Bibliography?, review: CitationReview?) -> CitationAssessment {
        assess(paper, bibliography: bibliography, review: review, body: TextIndex(paper.title + " " + paper.abstract))
    }

    func assess(_ paper: Paper, bibliography: Bibliography?, review: CitationReview?, body: TextIndex) -> CitationAssessment {
        let earlier = entries.filter { entry in
            !entry.publication.arxiv.contains(paper.id) &&
                !(entry.publication.date.flatMap { date in paper.date.isEmpty ? nil : date > paper.date } ?? false)
        }
        let cited = earlier.map(\.publication).filter { work in
            guard let bibliography else { return false }
            return bibliography.references.contains { reference in
                reference.recordID == work.id || (reference.arxiv.map { work.arxiv.contains($0) } ?? false)
                    || !Set(reference.dois).isDisjoint(with: work.dois)
                    || referenceMatch(reference.raw, work: work)
            } || bibliography.pdfText.map { referenceMatch($0, work: work) } == true
        }
        let matchingBenchmarks = benchmarks.indices.filter { benchmarks[$0].matchesInference(body.contains) }
        let candidates = earlier.compactMap { entry -> (work: Publication, terms: [String], score: Int, benchmark: ReadingBenchmark?)? in
            let matches = entry.phrases.filter(body.contains).map(\.label)
            let terms = matches.filter { phrase in
                !matches.contains(where: { $0.count > phrase.count && containsTerm(" " + $0 + " ", phrase) })
            }.sorted()
            let points = terms.reduce(0) { $0 + $1.split(separator: " ").count }
            if let index = matchingBenchmarks.first(where: entry.benchmarkIndices.contains) {
                let rule = benchmarks[index].rule
                return (entry.publication, [rule.citationConnection] + terms, max(points, 4), rule)
            }
            guard points >= 3 else { return nil }
            return (entry.publication, terms, points, nil)
        }.sorted { lhs, rhs in lhs.score == rhs.score ? lhs.work.id < rhs.work.id : lhs.score > rhs.score }
        if let review, let work = earlier.map(\.publication).first(where: { $0.id == review.workID }),
           !cited.contains(work), bibliography?.pdfText != nil {
            return CitationAssessment(level: .strong, publications: [work], terms: [],
                                      explanation: "Your full-text review recorded a specific connection and bibliography omission.")
        }
        let remaining = candidates.filter { candidate in !cited.contains(candidate.work) }
        if !cited.isEmpty {
            let note = remaining.isEmpty ? "" : " Other prior work may still merit review."
            return CitationAssessment(level: .alreadyCites, publications: cited + remaining.prefix(3).map(\.work),
                                      terms: remaining.first?.terms ?? [],
                                      explanation: "Matched \(cited.count) prior \(cited.count == 1 ? "work" : "works") in INSPIRE references or the PDF bibliography." + note)
        }
        if let match = remaining.first {
            let explanation = match.benchmark?.citationExplanation
                ?? "Shared terminology suggests prior work to compare. Check the paper’s claim and bibliography before drafting a request."
            return CitationAssessment(level: .possible, publications: remaining.prefix(4).map(\.work),
                                      terms: match.terms, explanation: explanation)
        }
        if paper.abstract.isEmpty || entries.isEmpty {
            return CitationAssessment(level: .unverified, publications: [], terms: [],
                                      explanation: entries.isEmpty ? "Sync the INSPIRE profile to compare prior publications." : "Load the abstract for a citation relevance screen.")
        }
        return CitationAssessment(level: .none, publications: [], terms: [],
                                  explanation: "The local screen found no specific prior result to compare.")
    }

    private func referenceMatch(_ text: String, work: Publication) -> Bool {
        guard !text.isEmpty else { return false }
        let lower = text.lowercased()
        let identifiers = work.arxiv + work.dois
        if identifiers.contains(where: { identifier in
            let pattern = #"(?<![A-Za-z0-9])"# + NSRegularExpression.escapedPattern(for: identifier.lowercased())
                + #"(?:v[1-9][0-9]*)?(?![A-Za-z0-9])"#
            return lower.range(of: pattern, options: .regularExpression) != nil
        }) { return true }
        let title = normalized(work.title)
        return title.split(separator: " ").count >= 5 && containsTerm(" " + normalized(text) + " ", title)
    }
}

public enum Inspire {
    private struct SearchResponse: Decodable {
        struct Hits: Decodable { let hits: [Hit]; let total: Int }
        let hits: Hits
    }
    private struct Hit: Decodable { let metadata: Metadata }
    private struct Metadata: Decodable {
        struct Title: Decodable { let title: String }
        struct Value: Decodable { let value: String }
        struct Ref: Decodable {
            struct Record: Decodable {
                let url: String?
                enum CodingKeys: String, CodingKey { case url = "$ref" }
            }
            struct Fields: Decodable { let arxiv_eprint: String?; let dois: [String]? }
            let record: Record?
            let reference: Fields?
            let raw_refs: [Value]?
        }
        let control_number: Int
        let titles: [Title]?
        let arxiv_eprints: [Value]?
        let dois: [Value]?
        let abstracts: [Value]?
        let earliest_date: String?
        let preprint_date: String?
        let citation_count: Int?
        let references: [Ref]?
    }

    public static func publications(for author: InspireAuthor, session: URLSession = .shared) async throws -> [Publication] {
        struct AuthorRecord: Decodable {
            struct Metadata: Decodable {
                struct Identifier: Decodable { let value: String; let schema: String }
                let ids: [Identifier]?
            }
            let metadata: Metadata
        }
        let profileURL = URL(string: "https://inspirehep.net/api/authors/\(author.id)")!
        let profile = try JSONDecoder().decode(AuthorRecord.self, from: await download(profileURL, session: session))
        let ids = profile.metadata.ids ?? []
        guard let identifier = ids.first(where: { $0.schema == "INSPIRE BAI" })?.value
                ?? ids.first(where: { $0.schema == "ORCID" })?.value else {
            throw MonitorError.invalid("This INSPIRE author record has no searchable author identifier.")
        }
        var url = URLComponents(string: "https://inspirehep.net/api/literature")!
        let parameters = [URLQueryItem(name: "q", value: "a \(identifier)"), URLQueryItem(name: "size", value: "100"),
                          URLQueryItem(name: "fields", value: "control_number,titles,arxiv_eprints,dois,abstracts,earliest_date,preprint_date")]
        var works: [Int: Publication] = [:]
        var page = 1
        while true {
            url.queryItems = parameters + [URLQueryItem(name: "page", value: String(page))]
            let data = try await download(url.url!, session: session)
            let result = try publicationPage(data)
            let previous = works.count
            for work in result.works { works[work.id] = work }
            if works.count == result.total { return works.values.sorted { $0.id > $1.id } }
            guard works.count > previous, works.count < result.total else { throw incompleteProfile }
            page += 1
        }
    }

    public static func parsePublications(_ data: Data) throws -> [Publication] {
        let result = try publicationPage(data)
        guard result.works.count == result.total else { throw incompleteProfile }
        return result.works
    }

    private static var incompleteProfile: MonitorError {
        .invalid("INSPIRE returned an incomplete bibliography. The cached profile was retained.")
    }

    private static func publicationPage(_ data: Data) throws -> (works: [Publication], total: Int) {
        let response = try JSONDecoder().decode(SearchResponse.self, from: data)
        let works = response.hits.hits.compactMap { hit -> Publication? in
            let meta = hit.metadata
            guard let title = meta.titles?.first?.title, !title.isEmpty else { return nil }
            return Publication(id: meta.control_number, title: title,
                               arxiv: meta.arxiv_eprints?.compactMap { ArxivID($0.value)?.base } ?? [],
                               dois: meta.dois?.map { $0.value.lowercased() } ?? [],
                               summary: meta.abstracts?.first.map { collapse($0.value) } ?? "",
                               date: meta.preprint_date ?? meta.earliest_date)
        }
        return (works, response.hits.total)
    }

    public static func references(for paper: Paper, session: URLSession = .shared) async throws -> Bibliography {
        do {
            return try parseReferences(await download(URL(string: "https://inspirehep.net/api/arxiv/\(paper.id)")!, session: session))
        } catch MonitorError.http(404, _) {
            throw MonitorError.noRecord
        }
    }

    public static func parseReferences(_ data: Data) throws -> Bibliography {
        let record = try JSONDecoder().decode(Hit.self, from: data).metadata
        var check = Bibliography()
        check.inspireRecord = record.control_number
        check.citationCount = record.citation_count
        check.references = record.references?.map {
            Reference(recordID: $0.record?.url.flatMap { URL(string: $0)?.lastPathComponent }.flatMap(Int.init),
                      arxiv: $0.reference?.arxiv_eprint.flatMap { ArxivID($0)?.base },
                      dois: $0.reference?.dois?.map { $0.lowercased() } ?? [],
                      raw: $0.raw_refs?.map(\.value).joined(separator: " ") ?? "")
        } ?? []
        return check
    }

    public static func bibliographyText(_ text: String) -> String? {
        let pattern = #"(?im)^\s*(?:[A-Z0-9IVX]+[. ]+)?(?:references|bibliography|works cited)\s*[:.]?\s*$"#
        guard let heading = text.range(of: pattern, options: .regularExpression) else { return nil }
        let body = String(text[heading.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count >= 70 else { return nil }
        return String(body.prefix(160_000))
    }
}
