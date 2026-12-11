import AppKit
import SwiftUI
import MonitorCore

enum Shelf: Hashable {
    case ranked, search, citations, scoops, offline
    case category(String)
    case list(UUID)
}

private enum PaperSort: String, CaseIterable {
    case usefulness = "Usefulness", newest = "Newest", title = "Title", relevance = "Search relevance"
}

private enum PaperFilter: String, CaseIterable {
    case all = "All papers", relevant = "Relevant", unread = "Unread", revisions = "Revisions"
    case excludingRevisions = "Exclude revisions"
}

private enum FeedRange: Equatable {
    case recent, latest, all, day(String)

    var label: String {
        switch self {
        case .recent: "Recent"
        case .latest: "Latest"
        case .all: "All dates"
        case .day(let day): displayDay(day)
        }
    }
}

struct MonitorWindow: View {
    let store: MonitorStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.desk) private var desk
    @Environment(\.scenePhase) private var scenePhase
    @State private var shelf: Shelf = .ranked
    @State private var selectedID: String?
    @State private var localQuery = ""
    @State private var onlineQuery = ""
    @State private var onlineField = ArxivSearchField.all
    @State private var sort = PaperSort.usefulness
    @State private var filter = PaperFilter.all
    @State private var feedRange = FeedRange.recent
    @State private var topic = ""
    @State private var showListEditor = false
    @State private var listName = ""
    @State private var editingList: UUID?
    @State private var listForPaper: Paper?
    @State private var deleteList: PaperList?
    @State private var reader: ReaderRequest?
    @State private var showCoverage = false
    @FocusState private var filterFocused: Bool

    private var title: String {
        switch shelf {
        case .ranked: "Ranked feed"
        case .search: "Search arXiv"
        case .citations: "Citation review"
        case .scoops: "Scooping watch"
        case .offline: "Offline PDFs"
        case .category(let category): category
        case .list(let id): store.library.lists.first { $0.id == id }?.name ?? "Reading list"
        }
    }

    private var isFeed: Bool {
        switch shelf { case .ranked, .category: true; default: false }
    }

    private var isReview: Bool { shelf == .citations || shelf == .scoops }

    private var activeCategory: String? {
        if case .category(let category) = shelf { return category }
        return nil
    }

    private var latestDay: String? {
        activeCategory.flatMap { store.library.categoryDates[$0] } ?? store.newestRelease
    }

    private var feedDays: Set<String>? {
        switch feedRange {
        case .recent: store.recentDays(category: activeCategory)
        case .latest: latestDay.map { [$0] }
        case .all: nil
        case .day(let day): [day]
        }
    }

    private var allReleaseDays: [String] {
        let categories = Set(activeCategory.map { [$0] } ?? store.categories)
        let dates = store.library.papers.values.compactMap {
            categories.isDisjoint(with: $0.categories) ? nil : $0.announcement
        }
        return Set(dates).sorted(by: >)
    }

    private var papers: [Paper] {
        let catalog = store.library.papers
        let ranks = store.rankings
        let reviews = store.library.scoopReviews
        let scoops = store.scoops
        let query = normalized(localQuery).split(separator: " ").map(String.init)
        let searchText = query.isEmpty ? [:] : store.filterText
        let source: [Paper]
        switch shelf {
        case .ranked, .category:
            let days = feedDays
            let categories = Set(activeCategory.map { [$0] } ?? store.categories)
            source = catalog.values.filter { paper in
                guard let day = paper.announcement, days?.contains(day) != false else { return false }
                return !categories.isDisjoint(with: paper.categories)
            }
        case .search:
            source = store.searchIDs.compactMap { catalog[$0] }
        case .list(let id):
            source = (store.library.lists.first { $0.id == id }?.papers ?? []).compactMap { catalog[$0] }
        case .offline:
            source = store.visibleOffline.compactMap { catalog[$0] }
        case .citations:
            source = catalog.values.filter { paper in
                if !query.isEmpty || ranks[paper.id]?.isHighPriority == true { return true }
                guard let level = store.citations[paper.id]?.level else { return false }
                return level != .none && (level != .unverified || store.library.referenceChecks[paper.evidenceKey] != nil)
            }
        case .scoops:
            source = catalog.values.filter { paper in
                !query.isEmpty || ranks[paper.id]?.isHighPriority == true ||
                scoops[paper.id]?.project != nil || reviews[paper.evidenceKey] != nil
            }
        }
        let filtered = source.filter { paper in
            if !topic.isEmpty, ranks[paper.id]?.topic != topic { return false }
            switch filter {
            case .all: break
            case .relevant:
                guard let match = ranks[paper.id]?.relevance, [.direct, .method, .adjacent].contains(match) else { return false }
            case .unread: if store.library.seen.contains(paper.id) { return false }
            case .revisions: if paper.kind != .revision { return false }
            case .excludingRevisions: if paper.kind == .revision { return false }
            }
            guard !query.isEmpty else { return true }
            let text = searchText[paper.id] ?? MonitorStore.searchableText(paper)
            return query.allSatisfy { text.contains($0) }
        }
        if sort == .relevance { return filtered }
        return filtered.sorted { lhs, rhs in
            if shelf == .citations, sort == .usefulness {
                let left = store.citations[lhs.id]?.level.priority ?? 0
                let right = store.citations[rhs.id]?.level.priority ?? 0
                if left != right { return left > right }
            }
            if shelf == .scoops, sort == .usefulness {
                let priority: [ScoopLevel: Int] = [.high: 3, .medium: 2, .low: 1, .unclear: 0]
                func value(_ paper: Paper) -> Int {
                    let level = reviews[paper.evidenceKey]?.level ?? scoops[paper.id]?.level ?? .unclear
                    return priority[level] ?? 0
                }
                if value(lhs) != value(rhs) { return value(lhs) > value(rhs) }
            }
            let leftScore = ranks[lhs.id]?.score ?? 0
            let rightScore = ranks[rhs.id]?.score ?? 0
            if sort == .usefulness, leftScore != rightScore { return leftScore > rightScore }
            if sort == .title, lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.id > rhs.id
        }
    }

    private var currentPaper: Paper? { selectedID.flatMap { store.library.papers[$0] } }
    private var defaultTab: PaperTab { shelf == .citations ? .citation : shelf == .scoops ? .scoop : .overview }

    var body: some View {
        let visible = papers
        HStack(spacing: 0) {
            sidebar.frame(width: 218)
            HSplitView {
                column(visible).frame(minWidth: 330, idealWidth: 410, maxWidth: 560, maxHeight: .infinity)
                Group {
                    if let reader {
                        PaperReader(request: reader, store: store) { self.reader = nil }.id(reader.id)
                    } else if let currentPaper {
                        PaperDetail(paper: currentPaper, store: store, initialTab: defaultTab,
                                    openPDF: { reader = ReaderRequest(paper: currentPaper, file: $0) },
                                    createList: { editList(paper: currentPaper) })
                            .id(currentPaper.id + title)
                    } else {
                        EmptyPanel(icon: "doc.text.magnifyingglass", title: "Choose a paper",
                                   detail: "Read the abstract, inspect references or open the PDF.")
                    }
                }
                .frame(minWidth: 405, maxWidth: .infinity, maxHeight: .infinity)
                .background(desk.paper)
            }
        }
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            if selectedID == nil || !ids.contains(selectedID!) {
                if reader == nil { selectedID = ids.first }
            }
        }
        .onChange(of: store.categories) { _, categories in
            if let activeCategory, !categories.contains(activeCategory) { navigate(.ranked) }
        }
        .task {
            await store.runSchedule()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await store.runSchedule() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.reloadOffline(); Task { await store.runSchedule() } }
        }
        .sheet(isPresented: $showListEditor) { listEditor }
        .alert("Remove reading list?", isPresented: Binding(get: { deleteList != nil }, set: { if !$0 { deleteList = nil } }),
               presenting: deleteList) { list in
            Button("Remove List", role: .destructive) {
                store.deleteList(list.id)
                if shelf == .list(list.id) { navigate(.ranked) }
                deleteList = nil
            }
            Button("Cancel", role: .cancel) { deleteList = nil }
        } message: { list in
            Text("Remove “\(list.name)” and its memberships? Saved papers and PDFs are kept.")
        }
        .alert(monitorAppName, isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.clearError() } })) {
            Button("OK") { store.clearError() }
        } message: { Text(store.error ?? "") }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.refresh() } } label: {
                    if store.refreshing { ProgressView().controlSize(.small) }
                    else { Label("Refresh", systemImage: "arrow.clockwise") }
                }
                .help("Refresh arXiv (⌘R)").disabled(store.refreshing)
            }
        }
    }

    private func navigate(_ destination: Shelf) {
        shelf = destination
        reader = nil
        localQuery = ""
        topic = ""
        filter = .all
        sort = destination == .search ? .relevance : .usefulness
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                    .resizable().frame(width: 35, height: 35).clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text(monitorAppName).font(desk.heading(17, weight: .semibold))
            }
            .padding(.horizontal, 17).padding(.top, 19).padding(.bottom, 23)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    sideHeading("Discover")
                    sideRow("Ranked feed", "line.3.horizontal.decrease", .ranked)
                    sideRow("Search arXiv", "magnifyingglass", .search)
                    sideRow("Citation review", "quote.opening", .citations,
                            count: store.citations.values.filter { $0.level == .strong }.count, alertColor: desk.red)
                    sideRow("Scooping watch", "scope", .scoops,
                            count: store.library.papers.values.filter { store.library.scoopReviews[$0.evidenceKey]?.level == .high }.count,
                            alertColor: desk.scoopColor(.high))
                    sideHeading("Categories").padding(.top, 15)
                    ForEach(store.categories, id: \.self) { category in
                        sideRow(category, category == store.categories.first ? "circle.inset.filled" : "circle",
                                .category(category), mono: true)
                    }
                    sideHeading("Library", action: { editList() }).padding(.top, 15)
                    sideRow("Offline PDFs", "arrow.down.to.line", .offline, count: store.visibleOffline.count)
                    ForEach(store.library.lists) { list in
                        sideRow(list.name, "bookmark", .list(list.id), count: list.papers.count)
                            .contextMenu {
                                Button("Rename…") { editList(list: list) }
                                Button("Remove List…", role: .destructive) { deleteList = list }
                            }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 16)
            }
            Divider().overlay(desk.border)
            Button { openSettings() } label: {
                Label("Settings", systemImage: "gearshape")
                    .font(desk.body(12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 13)
        }
        .foregroundStyle(desk.sidebarText)
        .background(desk.sidebar)
    }

    private func sideHeading(_ label: String, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(label.uppercased()).font(desk.metadata(10, weight: .bold))
                .tracking(1.5).foregroundStyle(desk.sidebarMuted)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let action {
                Button(action: action) {
                    Image(systemName: "plus").font(desk.body(12, weight: .medium)).frame(width: 22, height: 20)
                }.buttonStyle(.plain).help("New reading list").accessibilityLabel("New reading list")
            }
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 22)
    }

    private func sideRow(_ label: String, _ symbol: String, _ destination: Shelf, mono: Bool = false, count: Int? = nil, alertColor: Color? = nil) -> some View {
        let active = shelf == destination
        return Button {
            navigate(destination)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: mono ? 8 : 13, weight: .medium))
                    .foregroundStyle(active ? desk.sidebarAccent : desk.sidebarMuted).frame(width: 17)
                Text(label)
                    .font(mono ? desk.metadata(12, weight: active ? .semibold : .medium)
                               : desk.body(12, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let count, count > 0 {
                    Text(count, format: .number).font(desk.metadata(10)).foregroundStyle(alertColor ?? desk.sidebarMuted)
                }
            }
            .padding(.horizontal, 9).frame(height: 31)
            .background(active ? desk.sidebarSelection : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func column(_ visible: [Paper]) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(desk.heading(33))
                        .foregroundStyle(desk.ink).lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 5)
                    Menu {
                        Button("Refresh arXiv") { Task { await store.refresh() } }
                        Button("Reload recent listings") { Task { await store.refresh(includeRecent: true) } }
                        Button("Load recent abstracts") { Task { await store.enrichCurrent() } }
                            .disabled(!store.library.papers.values.contains { $0.abstract.isEmpty && $0.announcement != nil })
                        Button("Refresh status…") { showCoverage = true }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 16)).frame(width: 24)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Feed actions")
                    .popover(isPresented: $showCoverage, arrowEdge: .bottom) { coverageView }
                }
                headerMeta(visible.count)
                if shelf == .search {
                    HStack(spacing: 7) {
                        Picker("Search field", selection: $onlineField) {
                            ForEach(ArxivSearchField.allCases, id: \.self) { field in
                                Text(field.rawValue).tag(field)
                            }
                        }
                        .labelsHidden().fixedSize().accessibilityLabel("Search field")
                        TextField(onlineField.prompt, text: $onlineQuery)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { runSearch() }
                        Button("Search", action: runSearch).disabled(collapse(onlineQuery).isEmpty)
                    }
                }
                filterRow
            }
            .padding(.horizontal, 17).padding(.top, 17).padding(.bottom, 13)
            Divider()
            if isFeed, store.categories.isEmpty {
                VStack(spacing: 0) {
                    Spacer()
                    EmptyPanel(icon: "list.bullet.rectangle", title: "Choose your arXiv feeds",
                               detail: "Add category codes under Feeds & Interests to start your ranked feed.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Settings") { openSettings() }.padding(.top, 12)
                    Spacer()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                EmptyPanel(icon: emptyIcon, title: emptyTitle, detail: emptyDetail)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(visible) { paper in
                                PaperRow(paper: paper, rank: store.rankings[paper.id],
                                         read: store.library.seen.contains(paper.id), selected: selectedID == paper.id,
                                         feedback: store.library.feedback[paper.id],
                                         showDate: isFeed && (feedRange == .recent || feedRange == .all),
                                         showAssessments: shelf == .ranked,
                                         citation: shelf == .ranked || shelf == .citations ? store.citations[paper.id]?.level : nil,
                                         scoop: shelf == .ranked || shelf == .scoops
                                            ? (store.library.scoopReviews[paper.evidenceKey]?.level ?? store.scoops[paper.id]?.level)
                                            : nil) {
                                    selectedID = paper.id
                                    reader = nil
                                }
                                .id(paper.id)
                                .contextMenu { rowMenu(paper) }
                            }
                            if shelf == .search, store.searchHasMore {
                                Button("Load more") { Task { await store.loadMoreSearch() } }
                                    .disabled(store.searching).padding(10)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 9)
                    }
                    .onChange(of: shelf) { _, _ in
                        if let first = visible.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }
            }
            if let status = shelf == .search ? (store.searchError ?? store.message) : (store.filterWarning ?? store.busy["catch-up"] ?? store.message) {
                Divider()
                HStack {
                    Image(systemName: (store.searchError != nil && shelf == .search) || (shelf != .search && store.filterWarning != nil)
                          ? "exclamationmark.circle" : "info.circle")
                    Text(status).lineLimit(2)
                    Spacer()
                }
                .font(desk.body(11)).foregroundStyle(desk.secondary)
                .padding(.horizontal, 13).padding(.vertical, 8)
            }
        }
        .background(desk.canvas)
    }

    private func runSearch() {
        let query = onlineQuery
        let field = onlineField
        Task { await store.search(query, field: field) }
    }

    private func headerMeta(_ count: Int) -> some View {
        HStack(spacing: 7) {
            if isFeed {
                switch feedRange {
                case .recent: if let day = feedDays?.max() ?? latestDay { Text("Through \(displayDay(day)) ·") }
                case .latest: if let day = latestDay { Text("\(displayDay(day)) ·") }
                case .day(let day): Text("\(displayDay(day)) ·")
                case .all: EmptyView()
                }
            }
            Text("\(count) \(count == 1 ? "paper" : "papers")")
            if shelf == .search && store.searchTotal > count { Text("of \(store.searchTotal)") }
            if store.refreshing || store.searching || store.rebuilding {
                ProgressView().controlSize(.mini).padding(.leading, 3)
            }
            Spacer(minLength: 0)
        }
        .font(desk.metadata(11, weight: .medium)).foregroundStyle(desk.secondary)
    }

    private var filterRow: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(desk.secondary)
                TextField(isReview ? "Find any cached paper" : "Filter current view", text: $localQuery)
                    .textFieldStyle(.plain).focused($filterFocused)
                if !localQuery.isEmpty {
                    Button { localQuery = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        .accessibilityLabel("Clear filter")
                }
                Button("") { filterFocused = true }.keyboardShortcut("f").frame(width: 0, height: 0).opacity(0)
            }
            .padding(8).background(desk.paper, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(desk.border))
            HStack(spacing: 5) {
                Menu(filter.rawValue) {
                    ForEach(PaperFilter.allCases, id: \.self) { option in
                        Button { filter = option } label: { menuChoice(option.rawValue, filter == option) }
                    }
                }
                Menu(topic.isEmpty ? "All topics" : topic) {
                    Button { topic = "" } label: { menuChoice("All topics", topic.isEmpty) }
                    ForEach(store.topics.map(\.name), id: \.self) { value in
                        Button { topic = value } label: { menuChoice(value, topic == value) }
                    }
                }
                if isFeed {
                    Menu(feedRange.label) {
                        Button { feedRange = .recent } label: { menuChoice("Recent releases", feedRange == .recent) }
                        Button { feedRange = .latest } label: { menuChoice("Latest release", feedRange == .latest) }
                        Button { feedRange = .all } label: { menuChoice("All cached releases", feedRange == .all) }
                        Divider()
                        ForEach(allReleaseDays, id: \.self) { day in
                            Button { feedRange = .day(day) } label: { menuChoice(displayDay(day), feedRange == .day(day)) }
                        }
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(PaperSort.allCases.filter { $0 != .relevance || shelf == .search }, id: \.self) { option in
                        Button { sort = option } label: { menuChoice(option.rawValue, sort == option) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 23)
                }.fixedSize().accessibilityLabel("Sort papers").help("Sort by \(sort.rawValue.lowercased())")
            }
            .menuStyle(.borderlessButton)
            .font(desk.body(11, weight: .medium))
        }
    }

    @ViewBuilder private func menuChoice(_ value: String, _ active: Bool) -> some View {
        if active { Label(value, systemImage: "checkmark") } else { Text(value) }
    }

    @ViewBuilder private func rowMenu(_ paper: Paper) -> some View {
        Button("Read PDF") { selectedID = paper.id; reader = ReaderRequest(paper: paper, file: nil) }
        Button("Save PDF Offline") { Task { await store.savePDF(paper) } }
        Button("Copy BibTeX") { Task { await store.copyBibTeX(paper) } }.disabled(store.busy[paper.id] != nil)
        Button(store.library.seen.contains(paper.id) ? "Mark Unread" : "Mark Read") { store.toggleSeen(paper) }
        Menu("Reading Lists") {
            ForEach(store.library.lists) { list in
                Button { store.toggleList(list.id, paper: paper) } label: { menuChoice(list.name, list.papers.contains(paper.id)) }
            }
            Button("New List…") { editList(paper: paper) }
        }
    }

    private var emptyIcon: String {
        switch shelf {
        case .search: "magnifyingglass"
        case .citations: "quote.opening"
        case .scoops: "scope"
        case .offline: "tray"
        case .list: "bookmark"
        default: "list.bullet.rectangle"
        }
    }

    private var emptyTitle: String {
        if !localQuery.isEmpty || !topic.isEmpty || filter != .all { return "No matching papers" }
        if shelf == .search && store.searchCompleted { return "No search results" }
        if (shelf == .search && store.searching) || (isFeed && store.refreshing) { return "Checking arXiv" }
        switch shelf {
        case .search: return "Find a paper"
        case .citations: return "No citation candidates"
        case .scoops: return "No project matches"
        case .offline: return "No saved PDFs"
        case .list: return "This list is empty"
        default: return "No papers in this release"
        }
    }

    private var emptyDetail: String {
        if !localQuery.isEmpty || !topic.isEmpty || filter != .all { return "Try another search or clear the current filters." }
        switch shelf {
        case .search: return "Choose a search field or paste an arXiv link or identifier."
        case .citations: return "Compare a paper’s bibliography with your INSPIRE publications from the Citation tab."
        case .scoops: return "Use private projects in Settings to screen new papers for specific overlap."
        case .offline: return "Use Save PDF to keep a copy in your chosen folder."
        case .list: return "Open a paper and use Add to List to save it here."
        default: return store.refreshing ? "Reading the selected category listings." : "Refresh the feed or choose another release."
        }
    }

    private var coverageView: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Release coverage").font(.headline)
            ForEach(store.categories, id: \.self) { category in
                let scan = store.cover.first { $0.category == category }
                VStack(alignment: .leading, spacing: 2) {
                    Text(category + " · " + (scan?.latest ?? store.library.categoryDates[category] ?? "Pending")).font(.system(.caption, design: .monospaced))
                    if let issue = scan?.problem ?? scan?.historyNote { Text(issue).font(.caption).foregroundStyle(desk.ochre) }
                }
            }
            if let time = store.library.lastRefresh {
                Text("Last refresh \(time.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(width: 290, alignment: .leading).padding(14)
    }

    private func editList(list: PaperList? = nil, paper: Paper? = nil) {
        editingList = list?.id
        listName = list?.name ?? ""
        listForPaper = paper
        showListEditor = true
    }

    private var listEditor: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(editingList == nil ? "New reading list" : "Rename reading list").font(.title2)
            TextField("List name", text: $listName)
            HStack {
                Spacer()
                Button("Cancel") { showListEditor = false }.keyboardShortcut(.cancelAction)
                Button(editingList == nil ? "Create" : "Save") {
                    if store.addList(listName, renaming: editingList) {
                        if let listForPaper, let new = store.library.lists.last { store.toggleList(new.id, paper: listForPaper) }
                        showListEditor = false
                    }
                }.keyboardShortcut(.defaultAction).disabled(collapse(listName).isEmpty)
            }
        }.padding(22).frame(width: 335)
    }
}

private struct PaperRow: View {
    let paper: Paper
    let rank: Ranking?
    let read: Bool
    let selected: Bool
    let feedback: Feedback?
    let showDate: Bool
    let showAssessments: Bool
    let citation: CitationLevel?
    let scoop: ScoopLevel?
    let select: () -> Void
    @Environment(\.desk) private var desk
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Circle().fill(read ? .clear : desk.accent).frame(width: 5, height: 5)
                        .accessibilityLabel(read ? "Read" : "Unread")
                    Text(paper.categories.first ?? "arXiv")
                    if paper.kind == .revision { Text("·  Revision").foregroundStyle(desk.ochre) }
                    if showDate, let day = paper.announcement { Text("· \(displayDay(day, includeYear: false))") }
                    Spacer(minLength: 0)
                    if feedback == .useful { Image(systemName: "hand.thumbsup").accessibilityLabel("Useful") }
                    if feedback == .offTopic { Image(systemName: "hand.thumbsdown").accessibilityLabel("Off topic") }
                    if let rank { ImportanceMark(score: rank.score) }
                }
                .font(desk.metadata(10, weight: .semibold)).foregroundStyle(desk.secondary)
                PaperTitle(text: paper.title, size: 15, weight: .semibold)
                    .foregroundStyle(desk.ink).lineLimit(3).multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Text(authorLine(paper.authors)).lineLimit(1)
                    Spacer(minLength: 0)
                    if showAssessments {
                        relevanceBadge
                    } else if let scoop {
                        ScoopBadge(level: scoop)
                    } else if let citation {
                        Chip(title: citation.rawValue, color: citation == .strong ? desk.red : desk.ochre)
                    } else { relevanceBadge }
                }.font(desk.body(11)).foregroundStyle(desk.secondary)
                if showAssessments, citation != nil || scoop != nil {
                    HStack(spacing: 5) { assessmentBadges }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(selected ? desk.selection : (hovering ? desk.border.opacity(0.48) : .clear), in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .leading) {
                if selected { RoundedRectangle(cornerRadius: 1.5).fill(desk.accent).frame(width: 3).padding(.vertical, 8) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var relevanceBadge: some View {
        if let rank, rank.relevance != .other {
            Chip(title: rank.relevance.rawValue, color: rank.relevance == .adjacent ? desk.ochre : desk.accent)
        }
    }

    @ViewBuilder private var assessmentBadges: some View {
        if let citation {
            let (label, color): (String, Color) = switch citation {
            case .strong: ("Strong", desk.red)
            case .possible: ("Possible", desk.ochre)
            case .alreadyCites: ("Already cites", desk.accent)
            case .unverified: ("Unverified", desk.secondary)
            case .none: ("No case", desk.secondary)
            }
            Chip(title: "Cite · " + label, color: color)
                .accessibilityLabel("Citation: " + citation.rawValue).help(citation.rawValue)
        }
        if let scoop { ScoopBadge(level: scoop, labeled: true) }
    }
}

func authorLine(_ names: [String]) -> String {
    if names.isEmpty { return "Authors unavailable" }
    return names.count > 3 ? names.prefix(2).joined(separator: ", ") + " et al." : names.joined(separator: ", ")
}

private enum DayFormats {
    static let source: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        return parser
    }()

    static let long = display("MMM d yyyy")
    static let short = display("MMM d")

    private static func display(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = source.timeZone
        formatter.setLocalizedDateFormatFromTemplate(format)
        return formatter
    }
}

func displayDay(_ key: String, includeYear: Bool = true) -> String {
    guard let date = DayFormats.source.date(from: key) else { return key }
    return (includeYear ? DayFormats.long : DayFormats.short).string(from: date)
}
