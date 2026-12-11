import AppKit
import PDFKit
import Observation
import MonitorCore

@MainActor @Observable
final class MonitorStore {
    private(set) var library = Library()
    private(set) var rankings: [String: Ranking] = [:]
    private(set) var citations: [String: CitationAssessment] = [:]
    private(set) var scoops: [String: ScoopAssessment] = [:]
    private(set) var filterText: [String: String] = [:]
    private(set) var visibleOffline: Set<String> = []
    private(set) var refreshing = false
    private(set) var rebuilding = false
    private(set) var syncingProfile = false
    private(set) var searching = false
    private(set) var searchIDs: [String] = []
    private(set) var searchTotal = 0
    private(set) var searchCompleted = false
    private(set) var searchHasMore = false
    private(set) var copiedBibTeX: (key: String, source: BibTeXEntry.Source)?
    private(set) var cover: [CategoryScan] = []
    private(set) var searchError: String?
    private(set) var message: String?
    private(set) var error: String?
    private(set) var busy: [String: String] = [:]
    private(set) var inspectedPDFs: Set<String> = []

    @ObservationIgnored private let arxiv = ArxivClient()
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let cache: URL
    @ObservationIgnored private var defaults = ReadingDefaults()
    @ObservationIgnored private var indexRevision = 0
    @ObservationIgnored private var pendingIndexIDs: Set<String>?
    @ObservationIgnored private var searchRevision = 0
    @ObservationIgnored private var lastSearch: (query: String, field: ArxivSearchField, offset: Int)?
    @ObservationIgnored private var lastAutoAttempt = Date.distantPast
    @ObservationIgnored private var lastOverviewCheck = Date.distantPast
    @ObservationIgnored private var maySave = true

    init(root: URL? = nil, loadSeed: Bool = true, readingDefaults: ReadingDefaults? = nil) {
        let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let storage = MonitorEdition.storageName
        self.root = root ?? home.appendingPathComponent(storage, isDirectory: true)
        cache = (root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
            .appendingPathComponent(storage + " Reader", isDirectory: true)
        do { defaults = try readingDefaults ?? MonitorEdition.readingDefaults() }
        catch { self.error = "The edition’s reading defaults could not be loaded." }
        do {
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: storageURL.path) {
                do { library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: storageURL)) }
                catch {
                    maySave = false
                    throw MonitorError.invalid("The local library could not be opened. The existing library file was preserved.")
                }
            } else {
                if loadSeed, let url = Bundle.main.url(forResource: "Publications", withExtension: "json") {
                    library.publications = try JSONDecoder().decode([Publication].self, from: Data(contentsOf: url))
                }
                let setup = self.root.appendingPathComponent("PrivateResearch.json")
                if FileManager.default.fileExists(atPath: setup.path) {
                    library.profile = try JSONDecoder().decode(PrivateProfile.self, from: Data(contentsOf: setup))
                    persist()
                }
            }
        } catch { self.error = error.localizedDescription }
        reloadOffline()
        if !library.papers.isEmpty { rebuild() }
    }

    private var storageURL: URL { root.appendingPathComponent("Library.json") }
    var offlineDirectory: URL {
        library.offlineDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? root.appendingPathComponent("PDFs", isDirectory: true)
    }
    var categories: [String] { library.categories(using: defaults) }
    var topics: [ReadingTopic] { library.topics(using: defaults) }
    var inspireAuthor: InspireAuthor? { library.inspireAuthor(using: defaults) }
    var newestRelease: String? { categories.compactMap { library.categoryDates[$0] }.max() }
    func recentDays(category: String?) -> Set<String> {
        let snapshots = library.recentDaysByCategory ?? [:]
        let active = Set(category.map { [$0] } ?? categories)
        let dates = Set(active.flatMap { snapshots[$0] ?? [] })
        let latest = category.flatMap { library.categoryDates[$0] } ?? newestRelease
        if !dates.isEmpty { return dates.union(latest.map { [$0] } ?? []) }
        // Older libraries may have releases cached before the recent range was introduced.
        let cached = library.papers.values.compactMap { paper in
            active.isDisjoint(with: paper.categories) ? nil : paper.announcement
        }
        return Set(Set(cached).sorted().suffix(5)).union(latest.map { [$0] } ?? [])
    }

    var staleCategories: [String] {
        let current = newestRelease
        return categories.filter { library.categoryDates[$0] != current || library.categoryDates[$0] == nil }
    }
    var filterWarning: String? {
        let failed = cover.filter { $0.problem != nil }
        if !failed.isEmpty { return "Incomplete coverage · \(failed.map(\.category).joined(separator: ", "))" }
        if !cover.isEmpty, !staleCategories.isEmpty { return "Different release dates · \(staleCategories.joined(separator: ", "))" }
        if cover.contains(where: { $0.historyNote != nil }) { return "Recent listings may leave a gap in earlier releases." }
        return nil
    }

    private func persist() {
        guard maySave else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(library).write(to: storageURL, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch { self.error = "Could not save your library. \(error.localizedDescription)" }
    }

    private func rebuild(changed: Set<String>? = nil) {
        guard changed?.isEmpty != true else { return }
        let updated: Set<String>?
        if let changed, library.feedback.keys.allSatisfy({ !changed.contains($0) }) {
            updated = rebuilding ? pendingIndexIDs?.union(changed) : changed
        } else {
            updated = nil
        }
        pendingIndexIDs = updated
        indexRevision += 1
        let revision = indexRevision
        let snapshot = library
        let defaults = defaults
        rebuilding = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                let index = ScreeningIndex(library: snapshot, defaults: defaults)
                let papers: [Paper]
                if let updated {
                    papers = updated.compactMap { snapshot.papers[$0] }
                } else {
                    papers = Array(snapshot.papers.values)
                }
                var ranks: [String: Ranking] = [:]
                var candidates: [String: CitationAssessment] = [:]
                var matches: [String: ScoopAssessment] = [:]
                var filters: [String: String] = [:]
                for paper in papers {
                    let result = index.evaluate(paper, bibliography: snapshot.referenceChecks[paper.evidenceKey],
                                                review: snapshot.citationReviews[paper.evidenceKey])
                    ranks[paper.id] = result.rank
                    candidates[paper.id] = result.citation
                    matches[paper.id] = result.scoop
                    filters[paper.id] = Self.searchableText(paper)
                }
                return (ranks, candidates, matches, filters)
            }.value
            guard indexRevision == revision else { return }
            if updated != nil {
                rankings.merge(result.0) { _, latest in latest }
                citations.merge(result.1) { _, latest in latest }
                scoops.merge(result.2) { _, latest in latest }
                filterText.merge(result.3) { _, latest in latest }
            } else {
                (rankings, citations, scoops, filterText) = result
            }
            pendingIndexIDs = nil
            rebuilding = false
        }
    }

    nonisolated static func searchableText(_ paper: Paper) -> String {
        normalized([paper.title, paper.id, paper.authors.joined(separator: " "),
                    paper.categories.joined(separator: " "), paper.abstract].joined(separator: " "))
    }

    func report(_ problem: Error) { error = problem.localizedDescription }
    func clearError() { error = nil }

    func refresh(includeRecent: Bool = false) async {
        let feeds = categories
        guard !refreshing, !feeds.isEmpty else { return }
        refreshing = true
        message = nil
        defer {
            refreshing = false
            if !Set(categories).isSubset(of: Set(feeds)) { Task { await refresh() } }
        }
        let since = library.categoryDates
        let recentAnchors = library.recentAnchors ?? [:]
        let client = arxiv
        let results = await withTaskGroup(of: CategoryScan.self) { group in
            var iterator = feeds.makeIterator()
            for _ in 0..<2 {
                if let category = iterator.next() {
                    group.addTask { await client.scan(category, since: since[category],
                                                                recentAnchor: recentAnchors[category], includeRecent: includeRecent) }
                }
            }
            var completed: [CategoryScan] = []
            while let scan = await group.next() {
                completed.append(scan)
                if let category = iterator.next() {
                    group.addTask { await client.scan(category, since: since[category],
                                                                recentAnchor: recentAnchors[category], includeRecent: includeRecent) }
                }
            }
            return feeds.compactMap { category in completed.first { $0.category == category } }
        }
        let active = Set(categories)
        cover = results.filter { active.contains($0.category) }
        guard !cover.isEmpty else { return }
        var changed: Set<String> = []
        for result in cover {
            changed.formUnion(library.merge(result.papers))
            if let date = result.latest, date >= (library.categoryDates[result.category] ?? date) {
                library.categoryDates[result.category] = date
                if let recentDays = result.recentDays {
                    library.recentDaysByCategory = (library.recentDaysByCategory ?? [:]).merging(
                        [result.category: recentDays], uniquingKeysWith: { _, latest in latest })
                    library.recentAnchors = (library.recentAnchors ?? [:]).merging(
                        [result.category: date], uniquingKeysWith: { _, latest in latest })
                }
            }
        }
        let count = Set(cover.flatMap(\.papers).map(\.id)).count
        if cover.contains(where: { $0.latest != nil }) {
            library.lastRefresh = .now
            message = "\(count) unique papers checked"
            persist()
            rebuild(changed: changed)
            if cover.lazy.flatMap(\.papers).contains(where: { $0.kind == .catchUp && $0.abstract.isEmpty }) {
                Task { await enrichCurrent() }
            }
        } else {
            message = "Refresh failed · showing cached papers"
        }
    }

    func runSchedule() async {
        await refreshLinkedOverview()
        if inspireAuthor != nil, library.lastProfileSync.map({ Date().timeIntervalSince($0) > 604_800 }) != false {
            Task { await syncProfile(silent: true) }
        }
        guard library.autoRefresh, !categories.isEmpty else { return }
        let now = Date()
        let calendar = Calendar.autoupdatingCurrent
        let weekday = calendar.component(.weekday, from: now)
        let hour = calendar.component(.hour, from: now)
        let due = (2...6).contains(weekday) && hour >= 8 &&
            library.lastRefresh.map { !calendar.isDate($0, inSameDayAs: now) || cover.contains { $0.problem != nil } } != false
        let needsRecent = categories.contains { library.recentAnchors?[$0] == nil }
        guard needsRecent || library.papers.isEmpty || due, now.timeIntervalSince(lastAutoAttempt) >= 900 else { return }
        lastAutoAttempt = now
        await refresh()
    }

    private func refreshLinkedOverview() async {
        guard let path = library.profile.overviewPath, Date().timeIntervalSince(lastOverviewCheck) >= 900 else { return }
        lastOverviewCheck = .now
        let url = URL(fileURLWithPath: path)
        let current = await Task.detached(priority: .utility) {
            if url.pathExtension.lowercased() == "pdf" { return PDFDocument(url: url)?.string }
            return try? String(contentsOf: url, encoding: .utf8)
        }.value
        guard library.profile.overviewPath == path, let current, !collapse(current).isEmpty,
              current != library.profile.overview else { return }
        library.profile.overview = current
        library.profile.overviewNeedsReview = true
        persist()
    }

    func syncProfile(silent: Bool = false) async {
        guard !syncingProfile, let author = inspireAuthor else { return }
        syncingProfile = true
        defer {
            syncingProfile = false
            if let active = inspireAuthor, active != author { Task { await syncProfile(silent: true) } }
        }
        do {
            let works = try await Inspire.publications(for: author)
            guard inspireAuthor == author else { return }
            let recordsChanged = library.publications != works
            library.publications = works
            library.lastProfileSync = .now
            persist()
            if recordsChanged { rebuild() }
        } catch {
            if inspireAuthor == author, !silent || library.publications.isEmpty { self.error = error.localizedDescription }
        }
    }

    func search(_ query: String, field: ArxivSearchField) async {
        let clean = collapse(query)
        guard !clean.isEmpty else { return }
        searchIDs = []
        searchTotal = 0
        searchCompleted = false
        searchHasMore = false
        await loadSearch(query: clean, field: field, offset: 0)
    }

    func loadMoreSearch() async {
        guard searchHasMore, !searching, let lastSearch else { return }
        await loadSearch(query: lastSearch.query, field: lastSearch.field, offset: lastSearch.offset)
    }

    private func loadSearch(query: String, field: ArxivSearchField, offset: Int) async {
        searchRevision += 1
        let revision = searchRevision
        searchError = nil
        searching = true
        do {
            let results = try await arxiv.search(query, field: field, start: offset)
            guard revision == searchRevision else { return }
            let changed = library.merge(results.papers)
            var seen = Set(searchIDs)
            for paper in results.papers where seen.insert(paper.id).inserted { searchIDs.append(paper.id) }
            let nextOffset = offset + results.papers.count
            lastSearch = (query, field, nextOffset)
            searchTotal = results.total
            searchHasMore = !results.papers.isEmpty && nextOffset < results.total
            searchCompleted = true
            if !changed.isEmpty { persist() }
            rebuild(changed: changed)
        } catch {
            guard revision == searchRevision else { return }
            searchError = error.localizedDescription
        }
        if revision == searchRevision { searching = false }
    }

    func bibTeX(for paper: Paper) async -> BibTeXEntry {
        if let cached = library.bibTeX?[paper.evidenceKey] { return cached }
        return await BibTeX.lookup(paper)
    }

    func copyBibTeX(_ paper: Paper) async {
        guard busy[paper.id] == nil else { return }
        busy[paper.id] = "Getting BibTeX"
        defer { busy[paper.id] = nil }
        let entry = await bibTeX(for: paper)
        guard !Task.isCancelled else { return }
        copyBibTeX(entry, for: paper)
    }

    func copyBibTeX(_ entry: BibTeXEntry, for paper: Paper) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        copiedBibTeX = (paper.evidenceKey, entry.source)
        message = "Copied BibTeX from \(entry.source.rawValue)"
        if entry.source == .inspire, library.bibTeX?[paper.evidenceKey] == nil {
            var entries = library.bibTeX ?? [:]
            entries[paper.evidenceKey] = entry
            library.bibTeX = entries
            persist()
        }
    }

    func addList(_ proposed: String, renaming id: UUID? = nil) -> Bool {
        let name = collapse(proposed)
        guard !name.isEmpty else { return false }
        guard !library.lists.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            error = "A reading list already uses that name."
            return false
        }
        if let id {
            guard let index = library.lists.firstIndex(where: { $0.id == id }) else { return false }
            library.lists[index].name = name
        } else {
            library.lists.append(PaperList(name: name))
        }
        persist()
        return true
    }

    func deleteList(_ id: UUID) {
        library.lists.removeAll { $0.id == id }
        persist()
    }

    func toggleList(_ id: UUID, paper: Paper) {
        guard let index = library.lists.firstIndex(where: { $0.id == id }) else { return }
        if !library.lists[index].papers.insert(paper.id).inserted { library.lists[index].papers.remove(paper.id) }
        persist()
    }

    func toggleSeen(_ paper: Paper) {
        if !library.seen.insert(paper.id).inserted { library.seen.remove(paper.id) }
        persist()
    }

    func setFeedback(_ feedback: Feedback?, paper: Paper) {
        library.feedback[paper.id] = feedback
        persist()
        rebuild()
    }

    func setSettings(auto: Bool, model: String, profile: PrivateProfile, categories: [String],
                     topics: [ReadingTopic], author: InspireAuthor?) {
        let feedsChanged = self.categories != categories
        let authorChanged = self.inspireAuthor != author
        let rebuildAll = self.topics != topics || library.profile.projects != profile.projects || authorChanged
        library.autoRefresh = auto
        library.ollamaModel = collapse(model)
        library.profile = profile
        if feedsChanged {
            library.selectedCategories = categories
            cover = cover.filter { categories.contains($0.category) }
        }
        if self.topics != topics { library.readingTopics = topics }
        if authorChanged {
            library.inspireAuthorSelection = author.map { String($0.id) } ?? ""
            library.publications = []
            library.lastProfileSync = nil
        }
        persist()
        if rebuildAll { rebuild() }
        if feedsChanged && !categories.isEmpty { Task { await refresh() } }
        if authorChanged && author != nil { Task { await syncProfile() } }
    }

    func loadDetails(_ paper: Paper) async {
        guard paper.abstract.isEmpty, busy[paper.id] == nil else { return }
        busy[paper.id] = "Loading abstract"
        defer { busy[paper.id] = nil }
        do {
            guard let details = try await arxiv.details([paper.versionedID]).first else {
                throw MonitorError.invalid("No arXiv metadata was found for this paper.")
            }
            let changed = library.merge([details])
            if !changed.isEmpty { persist() }
            rebuild(changed: changed)
        } catch { report(error) }
    }

    func enrichCurrent() async {
        let dates = recentDays(category: nil)
        let feeds = Set(categories)
        let ids = library.papers.values.filter { paper in
            paper.abstract.isEmpty && paper.announcement.map(dates.contains) == true &&
                !feeds.isDisjoint(with: paper.categories)
        }.sorted { $0.date > $1.date }.map(\.versionedID)
        guard !ids.isEmpty, busy["catch-up"] == nil else { return }
        busy["catch-up"] = "Loading abstracts"
        defer { busy["catch-up"] = nil }
        var changed: Set<String> = []
        do {
            for start in stride(from: 0, to: ids.count, by: 60) {
                let end = min(start + 60, ids.count)
                busy["catch-up"] = "Loading abstracts \(start + 1)–\(end) of \(ids.count)"
                let papers = try await arxiv.details(Array(ids[start..<end]))
                changed.formUnion(library.merge(papers))
                if start % 180 == 120, !changed.isEmpty {
                    persist()
                    rebuild(changed: changed)
                    changed.removeAll()
                }
            }
        } catch {
            if !Task.isCancelled { message = "Some recent abstracts could not be loaded. Open a paper to retry." }
        }
        if !changed.isEmpty { persist() }
        rebuild(changed: changed)
    }

    func chooseFolder(_ url: URL) {
        library.offlineDirectory = url.path
        persist()
    }

    func reloadOffline() {
        var ids: Set<String> = []
        for id in library.offlineFiles.keys where !offlineURLs(id).isEmpty { ids.insert(id) }
        visibleOffline = ids
    }

    func offlineURLs(_ id: String) -> [URL] {
        let paths = library.offlineFiles[id] ?? []
        return paths.reversed().map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func showOffline(_ paper: Paper) {
        if let url = offlineURLs(paper.id).first { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func pdf(for paper: Paper) async throws -> URL {
        let filename = paper.versionedID.replacingOccurrences(of: "/", with: "-") + ".pdf"
        let cacheName = paper.version != nil ? filename : paper.evidenceKey.replacingOccurrences(of: "/", with: "-") + ".pdf"
        if let local = offlineURLs(paper.id).first(where: { $0.lastPathComponent == cacheName }) { return local }
        let target = cache.appendingPathComponent(cacheName)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let data = try await download(paper.pdfURL)
        guard data.prefix(8).starts(with: Data("%PDF-".utf8)) else {
            throw MonitorError.invalid("arXiv did not return a PDF.")
        }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
        return target
    }

    func notePDFInspection(_ paper: Paper) { inspectedPDFs.insert(paper.evidenceKey) }

    func savePDF(_ paper: Paper) async {
        guard busy[paper.id] == nil else { return }
        busy[paper.id] = "Saving PDF"
        let folder = offlineDirectory
        defer { busy[paper.id] = nil }
        do {
            let source = try await pdf(for: paper)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let version = paper.version != nil ? paper.versionedID : paper.evidenceKey
            let target = folder.appendingPathComponent(version.replacingOccurrences(of: "/", with: "-") + ".pdf")
            if source != target { try Data(contentsOf: source).write(to: target, options: .atomic) }
            var paths = library.offlineFiles[paper.id] ?? []
            paths.removeAll { $0 == target.path }
            paths.append(target.path)
            library.offlineFiles[paper.id] = paths
            reloadOffline()
            message = "PDF saved to \(folder.lastPathComponent)"
            persist()
        } catch { report(error) }
    }

    func checkReferences(_ paper: Paper, includePDF: Bool) async {
        guard busy[paper.id] == nil else { return }
        busy[paper.id] = includePDF ? "Checking bibliography" : "Checking INSPIRE"
        defer { busy[paper.id] = nil }
        var result = library.referenceChecks[paper.evidenceKey] ?? Bibliography()
        var notes: [String] = []
        do {
            let current = try await Inspire.references(for: paper)
            result.inspireRecord = current.inspireRecord
            result.citationCount = current.citationCount
            result.references = current.references
            if result.references.isEmpty { notes.append("INSPIRE currently exposes no indexed references.") }
        } catch { notes.append(error.localizedDescription) }
        if includePDF {
            do {
                let url = try await pdf(for: paper)
                let extracted = await Task.detached(priority: .userInitiated) {
                    PDFDocument(url: url)?.string.flatMap(Inspire.bibliographyText)
                }.value
                result.pdfText = extracted ?? result.pdfText
                if extracted == nil { notes.append("A reference section could not be extracted from this PDF.") }
            } catch { notes.append(error.localizedDescription) }
        }
        result.checkedAt = .now
        result.note = notes.isEmpty ? nil : notes.joined(separator: " ")
        library.referenceChecks[paper.evidenceKey] = result
        persist()
        rebuild(changed: [paper.id])
    }

    func saveScoop(_ review: ScoopReview?, paper: Paper) {
        library.scoopReviews[paper.evidenceKey] = review
        persist()
    }

    func saveCitation(_ review: CitationReview?, paper: Paper) {
        library.citationReviews[paper.evidenceKey] = review
        persist()
        rebuild(changed: [paper.id])
    }

    func runModel(_ paper: Paper) async {
        guard busy[paper.id] == nil else { return }
        busy[paper.id] = "Analyzing locally"
        let model = library.ollamaModel
        defer { busy[paper.id] = nil }
        do {
            library.analyses[paper.evidenceKey] = try await LocalModel.analyze(paper, model: model)
            persist()
        } catch { report(error) }
    }
}
