import Foundation
import PDFKit
import Testing
@testable import MonitorCore

struct MonitorCoreTests {
    @Test func testIdentifiers() {
        expectEqual(ArxivID("https://arxiv.org/pdf/hep-th/9711200v3.pdf?foo=1")?.value, "hep-th/9711200v3")
        expectEqual(ArxivID("arXiv:2612.04428v1")?.base, "2612.04428")
        expectNil(ArxivID("https://example.com/abs/2612.04428"))
        expectNil(ArxivID("../2612.04428"))
    }

    @Test func testListingsRetainCrossListsAndRevisions() throws {
        let listing = try ArxivListing.parse("""
        <h3>Showing new listings for Friday, 4 December 2026</h3>
        <div>Total of 2 entries</div><dl id='articles'>
        <h3>Cross submissions (showing 1 of 1 entries)</h3>
        <dt><a href ="/abs/2612.00001">arXiv:2612.00001</a></dt>
        <dd><div class='list-title mathjax'><span class='descriptor'>Title:</span> Cold &amp; hot</div>
        <div class='list-authors'><a>A. Curie</a>, <a>B. Noether</a></div>
        <div class='list-subjects'><span class="primary-subject">Cosmology (astro-ph.CO)</span>; Phenomenology (hep-ph)</div>
        <p class='mathjax'>A result with &#945; &lt; 1.</p></dd></dl><dl id="articles">
        <h3>Replacement submissions (showing 1 of 1 entries)</h3>
        <dt><a href="/abs/2401.00001">abstract</a><a href="https://arxiv.org/html/2401.00001v3">HTML</a></dt>
        <dd><div class="list-title">A revised paper</div></dd>
        </dl>
        """)
        expectEqual(listing.date, "2026-12-04")
        expectEqual(listing.papers[0].categories, ["astro-ph.CO", "hep-ph"])
        expectEqual(listing.papers[0].abstract, "A result with α < 1.")
        expectEqual(listing.papers[0].authors, ["A. Curie", "B. Noether"])
        expectEqual(listing.papers[0].kind, .crossList)
        expectEqual(listing.papers[1].version, 3)
        expectEqual(listing.papers[1].kind, .revision)
    }

    @Test func testAtomReadsVersionAndComments() throws {
        let xml = """
        <feed xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/" xmlns:arxiv="http://arxiv.org/schemas/atom">
          <opensearch:totalResults>1</opensearch:totalResults>
          <entry><id>https://arxiv.org/abs/2401.00001v2</id><title>Clouds</title>
          <summary>Title &amp; abstract</summary><published>2024-01-02T18:00:00Z</published>
          <arxiv:comment>Numerics extended.</arxiv:comment><author><name>Test Author</name></author>
          <category term="astro-ph.CO"/><category term="hep-ph"/><arxiv:primary_category term="hep-ph"/>
          </entry>
        </feed>
        """
        let data = try AtomResults.parse(Data(xml.utf8))
        expectEqual(data.total, 1)
        expectEqual(data.papers.first?.version, 2)
        expectEqual(data.papers.first?.categories, ["hep-ph", "astro-ph.CO"])
        expectEqual(data.papers.first?.comments, "Numerics extended.")
        expectEqual(data.papers.first?.abstract, "Title & abstract")
    }

    @Test func testRevisionCannotInheritOldReviewKey() {
        var old = Paper(id: "2401.00001", version: 1, title: "First", abstract: "Old text",
                        announcement: "2026-12-03", kind: .new)
        let replacement = Paper(id: old.id, title: "Updated", abstract: "New text", announcement: "2026-12-04", kind: .revision)
        old = old.merging(replacement)
        expectNil(old.version)
        expectEqual(old.evidenceKey, "2401.00001@2026-12-04")
        expectEqual(old.abstract, "New text")
        old = old.merging(Paper(id: old.id, version: 2, title: "Updated", abstract: "Detailed abstract"))
        expectEqual(old.version, 2)
        expectEqual(old.kind, .revision)
        expectEqual(old.announcement, "2026-12-04")
    }

    @Test func testRankingAndProjectFacets() {
        let ranker = ReadingRanker(papers: [:], feedback: [:],
                                   topics: [ReadingTopic(name: "Spectroscopy", strong: ["hydrogenic form factor"], isMethod: true)])
        let method = Paper(id: "2612.02000", title: "Exact hydrogenic form factors", abstract: "We obtain matrix elements for unequal Bohr radii.")
        let irrelevant = Paper(id: "2612.02001", title: "QCD jets", abstract: "A collider result.")
        expectEqual(ranker.evaluate(method).relevance, .method)
        expectGreater(ranker.evaluate(method).score, ranker.evaluate(irrelevant).score)
        var project = ResearchProject()
        project.system = "black hole binary"
        project.mechanism = "scalar cloud"
        project.deliverable = "capture cross section"
        let partial = Paper(id: "2612.02002", title: "Black hole binary", abstract: "We perturb a scalar cloud.")
        let shared = Paper(id: "2612.02003", title: "Black hole binary", abstract: "We calculate the capture cross section with a scalar cloud.")
        expectEqual(assessScoop(partial, projects: [project]).level, .low)
        expectEqual(assessScoop(shared, projects: [project]).level, .medium)
        expectEqual(assessScoop(shared, projects: []).level, .unclear)
    }

    @Test func testFeedbackLearnsOnDevice() {
        let examples = (1...6).map { index in
            Paper(id: "2612.0000\(index)", title: index <= 3 ? "Photoionization spectroscopy" : "Inclusive dijet scattering")
        }
        let ranker = ReadingRanker(papers: Dictionary(uniqueKeysWithValues: examples.map { ($0.id, $0) }),
                                   feedback: Dictionary(uniqueKeysWithValues: examples.enumerated().map { ($0.element.id, $0.offset < 3 ? .useful : .offTopic) }))
        expectGreater(ranker.evaluate(examples[0]).feedbackAdjustment, 0)
        expectLess(ranker.evaluate(examples[5]).feedbackAdjustment, 0)
    }

    @Test func testCitationEvidenceAndStrongCase() {
        let work = Publication(id: 42, title: "Precise capture cross sections of compact objects", arxiv: ["2401.00001"],
                               dois: ["10.1/test"], summary: "Numerical comparison", date: "2024-01-02")
        let paper = Paper(id: "2601.00002", title: "Precise capture cross sections", abstract: "For compact objects.",
                          announcement: "2026-01-04")
        let index = CitationIndex(publications: [work])
        expectEqual(index.assess(paper, bibliography: nil, review: nil).level, .possible)
        let review = CitationReview(workID: 42, passage: "Section 2", priorResult: "Capture cross section")
        expectNotEqual(index.assess(paper, bibliography: nil, review: review).level, .strong)
        var check = Bibliography()
        check.pdfText = "[1] A long reference to another paper on an unrelated topic, arXiv:2401.000010."
        expectEqual(index.assess(paper, bibliography: check, review: review).level, .strong)
        check.references = [Reference(recordID: 42)]
        expectEqual(index.assess(paper, bibliography: check, review: review).level, .alreadyCites)
        check.references = []
        check.pdfText = "[1] arXiv:2401.00001v2"
        expectEqual(index.assess(paper, bibliography: check, review: nil).level, .alreadyCites)
    }

    @Test func testLibraryPersistsMembershipAndPrivateProjects() throws {
        var library = Library()
        library.lists[0].papers.insert("2601.00002")
        var project = ResearchProject()
        project.title = "Local project"
        library.profile.projects = [project]
        let roundTrip = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
        expectEqual(roundTrip.lists[0].papers, ["2601.00002"])
        expectEqual(roundTrip.profile.projects.first?.title, "Local project")
    }

    @Test func testLiveFixturesWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["PAPER_MONITOR_FIXTURES"] else { return }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        var combined = Library()
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let categories = files.filter { $0.pathExtension == "html" }.map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0 != "recent" && ArxivCategory.isValid($0) }
        for category in categories {
            let listing = try ArxivListing.parse(String(contentsOf: dir.appendingPathComponent(category + ".html"), encoding: .utf8))
            expectEqual(listing.papers.count, listing.total, category)
            expectTrue(listing.papers.contains { !$0.abstract.isEmpty }, category)
            combined.merge(listing.papers)
        }
        expectFalse(combined.papers.isEmpty)
        let publications = try Inspire.parsePublications(Data(contentsOf: dir.appendingPathComponent("publications.json")))
        expectTrue(publications.contains { !$0.arxiv.isEmpty })
        let recent = try ArxivListing.parse(String(contentsOf: dir.appendingPathComponent("recent.html"), encoding: .utf8), recent: true)
        expectEqual(recent.papers.count, recent.total)
        expectGreater(Set(recent.papers.compactMap(\.announcement)).count, 1)
        let atom = try AtomResults.parse(Data(contentsOf: dir.appendingPathComponent("atom.xml")))
        expectEqual(atom.papers.first?.versionedID, "2312.06768v2")
        let citation = try Inspire.parseReferences(Data(contentsOf: dir.appendingPathComponent("citation.json")))
        expectGreater(citation.references.count, 10)
        let pdf = try #require(PDFDocument(url: dir.appendingPathComponent("test.pdf")))
        expectGreater(pdf.pageCount, 5)
        let fullText = try #require(pdf.string)
        expectTrue(Inspire.bibliographyText(fullText) != nil)
    }

    @Test func testOllamaIfConfigured() async throws {
        guard let model = ProcessInfo.processInfo.environment["PAPER_MONITOR_OLLAMA_SMOKE"] else { return }
        let paper = Paper(id: "2401.11111", title: "Ultralight scalar halos",
                          abstract: "We compute the velocity distribution of ultralight scalar dark matter around a spherical mass. Solving the wave equation, we find that diffraction suppresses the central density enhancement below the classical result.")
        let result = try await LocalModel.analyze(paper, model: model)
        expectFalse(result.result.isEmpty)
        expectFalse(result.relevance.isEmpty)
    }
}


private func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", at location: SourceLocation = #_sourceLocation) {
    #expect(a == b, Comment(rawValue: message), sourceLocation: location)
}
private func expectNotEqual<T: Equatable>(_ a: T, _ b: T, at location: SourceLocation = #_sourceLocation) {
    #expect(a != b, sourceLocation: location)
}
private func expectNil<T>(_ value: T?, at location: SourceLocation = #_sourceLocation) {
    #expect(value == nil, sourceLocation: location)
}
private func expectTrue(_ value: Bool, _ message: String = "", at location: SourceLocation = #_sourceLocation) {
    #expect(value, Comment(rawValue: message), sourceLocation: location)
}
private func expectFalse(_ value: Bool, at location: SourceLocation = #_sourceLocation) {
    #expect(!value, sourceLocation: location)
}
private func expectGreater<T: Comparable>(_ a: T, _ b: T, at location: SourceLocation = #_sourceLocation) {
    #expect(a > b, sourceLocation: location)
}
private func expectLess<T: Comparable>(_ a: T, _ b: T, at location: SourceLocation = #_sourceLocation) {
    #expect(a < b, sourceLocation: location)
}
