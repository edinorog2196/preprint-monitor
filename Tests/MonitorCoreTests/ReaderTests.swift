import Foundation
import Testing
@testable import MonitorCore

struct ReaderTests {
    @Test func searchParametersFollowTheChosenField() throws {
        let title = try ArxivSearchField.title.parameters(for: "\"wave dark matter\" focusing")
        #expect(title.first == URLQueryItem(name: "search_query", value: #"ti:"wave dark matter" AND ti:"focusing""#))
        let author = try ArxivSearchField.author.parameters(for: "Rao, Maya")
        #expect(author.first?.value?.contains(#"au:"Maya Rao""#) == true)
        let category = try ArxivSearchField.category.parameters(for: "astro-ph.CO")
        #expect(category.first?.value == "cat:astro-ph.CO")
        let identifier = try ArxivSearchField.identifier.parameters(for: "https://arxiv.org/abs/2112.00101v2")
        #expect(identifier == [URLQueryItem(name: "id_list", value: "2112.00101v2")])
        #expect(throws: MonitorError.self) { try ArxivSearchField.identifier.parameters(for: "bad id") }
    }

    @Test func feedAndAtomPreserveMathAndParagraphs() throws {
        let html = #"""
        <h3>Showing new listings for Friday, 4 December 2026</h3>
        <div>Total of 1 entries</div><dl id="articles">
        <h3>New submissions</h3><dt><a href="/abs/2612.00100">arXiv</a></dt>
        <dd><div class="list-title">A result</div><p class="mathjax">
          **First paragraph** with $x_i &lt; 2$.

          Second with \(\alpha\).
        </p></dd></dl>
        """#
        let listing = try ArxivListing.parse(html)
        let expected = "**First paragraph** with $x_i < 2$.\n\n" + #"Second with \(\alpha\)."#
        #expect(listing.papers.first?.abstract == expected)
        let atom = #"""
        <feed xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/">
        <opensearch:totalResults>1</opensearch:totalResults>
        <entry><id>https://arxiv.org/abs/2612.00100v1</id><title>A result</title><summary>**First paragraph** with $x_i &lt; 2$.

        Second with \(\alpha\).</summary></entry></feed>
        """#
        #expect(try AtomResults.parse(Data(atom.utf8)).papers.first?.abstract == expected)
    }

    @Test func bibTeXParsesInspireAndConstructsAnOfflineFallback() {
        let record = """
        @article{Patel:2021abc,
            author = "Patel, Dev and Rao, Maya",
            eprint = "2112.00101"
        }
        """
        #expect(BibTeX.parse(Data(record.utf8)) == record)
        #expect(BibTeX.parse(Data("<html>@article</html>".utf8)) == nil)
        let paper = Paper(id: "2112.00101", version: 2, title: #"Gravitational focusing & $m_x$"#,
                          authors: ["Dev Patel", "Maya Rao"], categories: ["hep-ph"])
        let fallback = BibTeX.local(paper)
        #expect(fallback.source == .local)
        #expect(fallback.text.contains(#"title = {{Gravitational focusing \& $m_x$}}"#))
        #expect(fallback.text.contains("year = {2021}"))
        #expect(fallback.text.contains("eprint = {2112.00101v2}"))
    }

    @Test func lymanAlphaInferenceCanBeAdjacentAndHighPriority() {
        let ranker = benchmarkRanker
        let abstract = "We forecast DESI sensitivity to step-like suppression of the matter power spectrum, comparing a compressed likelihood with a full-shape analysis and simulation-based priors."
        for spelling in ["Lyman-$α$", #"Lyman-$\alpha$"#, "Lyα"] {
            let paper = Paper(id: "2612.00005",
                              title: "Measuring power suppression with the \(spelling) forest?",
                              abstract: abstract, categories: ["astro-ph.CO", "hep-ph"])
            let result = ranker.evaluate(paper)
            #expect(result.relevance == .adjacent)
            #expect(result.score == 80)
            #expect(result.priorityReason != nil)
        }

        let passingMention = Paper(id: "2612.00001", title: "Quasar selection from optical imaging",
                                   abstract: "We discuss Lyman-α contaminants and report an alternate selection function.")
        #expect(ranker.evaluate(passingMention).priorityReason == nil)
        #expect(ranker.evaluate(passingMention).score < 80)
    }

    @Test func inferenceBenchmarkFindsComparablePublishedWorkWithoutClaimingAnOmission() {
        let work = Publication(id: 42, title: "Simulation constraints on nonthermal relics",
                               arxiv: ["2506.00001"], dois: [], summary: #"Uses Lyman-<math display="inline"><mi>α</mi></math> data and warm dark matter limits to derive lower mass bounds."#,
                               date: "2025-06-16")
        let paper = Paper(id: "2612.00005", title: "Measuring power suppression with the Lyman-$α$ forest?",
                          abstract: "We forecast limits on step-like suppression using a compressed likelihood, full-shape analysis and simulation-based priors.",
                          published: "2026-12-01")
        let index = CitationIndex(publications: [work], benchmarkRules: [benchmark])
        let candidate = index.assess(paper, bibliography: nil, review: nil)
        #expect(candidate.level == .possible)
        #expect(candidate.publications.map(\.id) == [work.id])
        var bibliography = Bibliography()
        bibliography.references = [Reference(arxiv: "2506.00001")]
        #expect(index.assess(paper, bibliography: bibliography, review: nil).level == .alreadyCites)

        var project = ResearchProject()
        project.system = "Lyman-alpha"
        project.mechanism = "Particle-mesh code"
        project.deliverable = "Binary classification pipeline"
        #expect(benchmarkRanker.evaluate(paper).isHighPriority)
        #expect(assessScoop(paper, projects: [project]).level == .low)
    }

    @Test func existingLibrariesDecodeBeforeRecentAndBibTeXFields() throws {
        var library = Library()
        library.categoryDates = ["hep-ph": "2026-12-04"]
        let original = try JSONEncoder().encode(library)
        let restored = try JSONDecoder().decode(Library.self, from: original)
        #expect(restored.categoryDates == library.categoryDates)
        #expect(restored.recentAnchors == nil)
        #expect(restored.recentDaysByCategory == nil)
        #expect(restored.bibTeX == nil)
    }

    @Test func mergeReportsOnlyChangedPapers() {
        var library = Library()
        var paper = Paper(id: "2601.01234", title: "Test")
        #expect(library.merge([paper]) == [paper.id])
        #expect(library.merge([paper]).isEmpty)
        paper.abstract = "More metadata."
        #expect(library.merge([paper, paper]) == [paper.id])
        #expect(library.merge([paper]).isEmpty)
    }

    @Test func editionDefaultsAllowEmptySelections() throws {
        let library = Library()
        let empty = ReadingDefaults()
        #expect(library.categories(using: empty).isEmpty)
        #expect(library.topics(using: empty).isEmpty)
        #expect(library.inspireAuthor(using: empty) == nil)

        var configured = library
        configured.selectedCategories = ["cond-mat.stat-mech", "cs.AI"]
        configured.inspireAuthorSelection = "https://inspirehep.net/authors/123/"
        let restored = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(configured))
        #expect(restored.categories(using: empty) == ["cond-mat.stat-mech", "cs.AI"])
        #expect(restored.inspireAuthor(using: empty)?.id == 123)
        #expect(ArxivCategory.isValid("cond-mat.stat-mech"))
        #expect(!ArxivCategory.isValid("cs.AI/../"))
        #expect(InspireAuthor("https://example.com/authors/123") == nil)
    }

    private var benchmark: ReadingBenchmark {
        ReadingBenchmark(anchor: "lyman alpha", signals: ["step-like suppression", "warm dark matter"],
                         methods: ["compressed likelihood", "full shape analysis", "simulation based priors"],
                         priorityReason: "Power suppression benchmark",
                         citationConnection: "Simulated power suppression",
                         citationExplanation: "Compare the simulations and inference methods.")
    }

    private var benchmarkRanker: ReadingRanker {
        ReadingRanker(papers: [:], feedback: [:],
                      topics: [ReadingTopic(name: "Small-scale structure", related: ["lyman alpha"])],
                      benchmarkRules: [benchmark])
    }
}
