import AppKit
import SwiftUI
import MonitorCore

enum PaperTab: String, CaseIterable {
    case overview = "Overview", citation = "Citation", scoop = "Scooping"
}

struct PaperDetail: View {
    let paper: Paper
    let store: MonitorStore
    let initialTab: PaperTab
    let openPDF: (URL?) -> Void
    let createList: () -> Void
    @Environment(\.desk) private var desk
    @State private var tab: PaperTab = .overview
    @State private var reviewSheet = false

    private var rank: Ranking? { store.rankings[paper.id] }
    private var citation: CitationAssessment? { store.citations[paper.id] }
    private var scoop: ScoopAssessment? { store.scoops[paper.id] }
    private var bibliography: Bibliography? { store.library.referenceChecks[paper.evidenceKey] }
    private var citationReview: CitationReview? { store.library.citationReviews[paper.evidenceKey] }
    private var scoopReview: ScoopReview? { store.library.scoopReviews[paper.evidenceKey] }
    private var working: Bool { store.busy[paper.id] != nil }
    private var inspected: Bool { store.inspectedPDFs.contains(paper.evidenceKey) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                header
                actions
                Divider().overlay(desk.border)
                tabs
                switch tab {
                case .overview: overview
                case .citation: citationContent
                case .scoop: scoopContent
                }
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 30)
            .frame(maxWidth: 850, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(desk.paper)
        .onAppear { tab = initialTab }
        .task(id: paper.id) {
            if paper.abstract.isEmpty { await store.loadDetails(paper) }
        }
        .sheet(isPresented: $reviewSheet) {
            if tab == .citation {
                CitationEditor(paper: paper, store: store, bibliography: bibliography, review: citationReview)
            } else if tab == .scoop {
                ScoopEditor(paper: paper, store: store, assessment: scoop, review: scoopReview)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Link(destination: paper.abstractURL) {
                    Text(paper.versionedID).underline()
                }
                .font(desk.metadata(11, weight: .semibold))
                .foregroundStyle(desk.accent)
                .help("Open this paper on arXiv")
                .contextMenu {
                    Button("Copy arXiv Link", action: copyArxivLink)
                }
                if let category = paper.categories.first { Chip(title: category) }
                if paper.kind != .search { Chip(title: paper.kind.rawValue, color: paper.kind == .revision ? desk.ochre : desk.secondary) }
                Spacer(minLength: 0)
                if let day = paper.announcement ?? paper.published {
                    Text(displayDay(day)).font(desk.metadata(11)).foregroundStyle(desk.secondary)
                }
            }
            PaperTitle(text: paper.title, size: 32, typesetMath: true)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !paper.authors.isEmpty {
                Text(paper.authors.joined(separator: ", ")).font(desk.body())
                    .foregroundStyle(desk.secondary).textSelection(.enabled)
            }
            if paper.categories.count > 1 {
                Text(paper.categories.dropFirst().joined(separator: "  ·  "))
                    .font(desk.metadata(11)).foregroundStyle(desk.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button { openPDF(nil) } label: {
                    Label("Read PDF", systemImage: "book").foregroundStyle(desk.accentLabel)
                }.buttonStyle(.borderedProminent).tint(desk.accent)
                Menu {
                    Button("Save to Offline Folder") { Task { await store.savePDF(paper) } }.disabled(working)
                    if !store.offlineURLs(paper.id).isEmpty {
                        Button("Show in Finder") { store.showOffline(paper) }
                        Divider()
                        ForEach(store.offlineURLs(paper.id), id: \.self) { url in
                            Button(url.lastPathComponent) { openPDF(url) }
                        }
                    }
                } label: {
                    Label(store.visibleOffline.contains(paper.id) ? "Saved PDF" : "Save PDF",
                          systemImage: store.visibleOffline.contains(paper.id) ? "checkmark.circle" : "arrow.down.to.line")
                }.fixedSize()
                Menu {
                    ForEach(store.library.lists) { list in
                        Button { store.toggleList(list.id, paper: paper) } label: {
                            if list.papers.contains(paper.id) { Label(list.name, systemImage: "checkmark") }
                            else { Text(list.name) }
                        }
                    }
                    Divider()
                    Button("New List…", action: createList)
                } label: {
                    Label("Add to List", systemImage: "bookmark")
                }.fixedSize()
                Spacer(minLength: 1)
                Menu {
                    Button(store.library.seen.contains(paper.id) ? "Mark Unread" : "Mark Read") { store.toggleSeen(paper) }
                    Button("Useful") { store.setFeedback(.useful, paper: paper) }
                    Button("Off Topic") { store.setFeedback(.offTopic, paper: paper) }
                    if store.library.feedback[paper.id] != nil { Button("Clear Feedback") { store.setFeedback(nil, paper: paper) } }
                    Divider()
                    Link("Open on arXiv", destination: paper.abstractURL)
                    Button("Copy BibTeX") { Task { await store.copyBibTeX(paper) } }.disabled(working)
                    Button("Copy arXiv Link", action: copyArxivLink)
                } label: { Image(systemName: "ellipsis").frame(width: 21) }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("Paper actions")
            }
            if let progress = store.busy[paper.id] {
                HStack(spacing: 5) { ProgressView().controlSize(.mini); Text(progress).font(.caption) }
                    .foregroundStyle(desk.secondary)
            }
        }.controlSize(.small)
    }

    private func copyArxivLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paper.abstractURL.absoluteString, forType: .string)
    }

    private var tabs: some View {
        HStack(spacing: 16) {
            ForEach(PaperTab.allCases, id: \.self) { value in
                Button {
                    tab = value
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(value.rawValue).font(desk.body(12, weight: tab == value ? .bold : .medium))
                            .foregroundStyle(tab == value ? desk.accent : desk.secondary)
                        Rectangle().fill(tab == value ? desk.accent : .clear).frame(height: 2)
                    }.fixedSize(horizontal: true, vertical: false)
                }.buttonStyle(.plain).accessibilityAddTraits(tab == value ? .isSelected : [])
            }
            Spacer()
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let rank {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        SectionLabel(title: "Reading priority")
                        Spacer()
                        ImportanceMark(score: rank.score, expanded: true)
                            .help("Relevance score from topics and your feedback")
                    }
                    HStack {
                        Text(rank.topic).font(desk.heading(18, weight: .semibold)).foregroundStyle(desk.ink)
                        if rank.relevance != .other { Chip(title: rank.relevance.rawValue) }
                    }
                    if let reason = rank.priorityReason { textBlock(reason) }
                    if !rank.evidence.isEmpty { textBlock("Matched in the title or abstract: " + rank.evidence.joined(separator: ", ") + ".") }
                    if rank.projectAdjustment > 0 { textBlock("Project overlap added \(rank.projectAdjustment) points.") }
                    if paper.abstract.isEmpty { textBlock("Provisional ranking from the title.") }
                    if rank.feedbackAdjustment != 0 { textBlock("Your feedback adjusted the score by \(rank.feedbackAdjustment.formatted(.number.sign(strategy: .always()))).") }
                    if let vote = store.library.feedback[paper.id] { Chip(title: vote.rawValue) }
                }
                .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                .background(desk.selection.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
            }
            VStack(alignment: .leading, spacing: 9) {
                SectionLabel(title: "Abstract")
                if paper.abstract.isEmpty {
                    textBlock(working ? "Loading abstract…" : "The abstract is unavailable.")
                    if !working { Button("Load Abstract") { Task { await store.loadDetails(paper) } } }
                } else { AbstractText(text: paper.abstract) }
            }
            BibTeXPreview(paper: paper, store: store)
                .id(paper.evidenceKey)
            if !paper.comments.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    SectionLabel(title: paper.kind == .revision ? "arXiv version comments" : "arXiv comments")
                    textBlock(paper.comments)
                    if paper.kind == .revision {
                        Link("Inspect version history", destination: paper.abstractURL)
                    }
                }
            }
            if !store.library.ollamaModel.isEmpty || store.library.analyses[paper.evidenceKey] != nil {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(title: "Local model summary")
                    if let analysis = store.library.analyses[paper.evidenceKey] {
                        textBlock(analysis.result)
                        SectionLabel(title: "Research connection")
                        textBlock(analysis.relevance)
                    }
                    if !store.library.ollamaModel.isEmpty {
                        Button(store.library.analyses[paper.evidenceKey] == nil ? "Analyze Abstract" : "Analyze Again") {
                            Task { await store.runModel(paper) }
                        }.disabled(working || paper.abstract.isEmpty)
                    }
                }
            }
        }
    }

    private var citationContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                SectionLabel(title: "Citation assessment")
                if let citation { Chip(title: citation.level.rawValue, color: citation.level == .strong ? desk.red : desk.accent) }
                Spacer()
            }
            if let citation { textBlock(citation.explanation) }
            if let bibliography {
                VStack(alignment: .leading, spacing: 4) {
                    if let id = bibliography.inspireRecord {
                        Link("INSPIRE record \(id)", destination: URL(string: "https://inspirehep.net/literature/\(id)")!)
                    }
                    if let count = bibliography.citationCount { textBlock("INSPIRE citation count: \(count)") }
                    if !bibliography.references.isEmpty { textBlock("\(bibliography.references.count) indexed references checked.") }
                    if bibliography.pdfText != nil { textBlock("Reference section extracted from this PDF.") }
                    if let note = bibliography.note { textBlock(note) }
                }
            }
            HStack {
                Button("Check INSPIRE") { Task { await store.checkReferences(paper, includePDF: false) } }
                Button("Check PDF Bibliography") { Task { await store.checkReferences(paper, includePDF: true) } }
            }.disabled(working)
            if let candidates = citation?.publications, !candidates.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    SectionLabel(title: "Prior publications")
                    ForEach(candidates) { work in
                        Link(work.title, destination: work.url).font(desk.body(weight: .medium))
                        if let id = work.arxiv.first { Text(id).font(.system(.caption, design: .monospaced)).foregroundStyle(desk.secondary) }
                    }
                    if let terms = citation?.terms, !terms.isEmpty { textBlock("Connection: " + terms.joined(separator: ", ") + ".") }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Button(citationReview == nil ? "Record Citation Review…" : "Edit Citation Review…") { reviewSheet = true }
                    .disabled(store.library.publications.isEmpty || bibliography?.pdfText == nil || (!inspected && citationReview == nil))
                if citationReview == nil, !inspected || bibliography?.pdfText == nil {
                    textBlock("Open the PDF and check its bibliography to record a strong case.")
                }
                if let review = citationReview, citation?.level == .strong,
                   let work = store.library.publications.first(where: { $0.id == review.workID }) {
                    Divider()
                    SectionLabel(title: "Citation request draft")
                    let draft = "I read your discussion of \(review.passage). You may also find our paper “\(work.title)” relevant (\(work.url.absoluteString)), particularly its result on \(review.priorResult). Would you consider citing it in that discussion?"
                    textBlock(draft)
                    Button("Copy Draft") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(draft, forType: .string)
                    }
                }
            }
        }
    }

    private var scoopContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                SectionLabel(title: "Scooping probability")
                if let level = scoopReview?.level ?? scoop?.level { ScoopBadge(level: level) }
                Spacer()
            }
            textBlock("Qualitative assessment of overlap with a planned result.")
            if let review = scoopReview {
                Text(review.project).font(desk.heading(19, weight: .semibold)).foregroundStyle(desk.ink)
                reviewLine("Overlap", review.overlap)
                reviewLine("Difference", review.difference)
                reviewLine("Remaining novelty or next step", review.nextStep)
                reviewLine("Confidence", review.confidence)
            } else if let scoop {
                if let project = scoop.project {
                    Text(project.title).font(desk.heading(19, weight: .semibold)).foregroundStyle(desk.ink)
                    reviewLine("Planned result", project.outcome)
                    reviewLine("Signals found", scoop.matchingFacets.joined(separator: ", "))
                    reviewLine("Matching wording", scoop.evidence.joined(separator: ", "))
                }
                textBlock(scoop.explanation)
                reviewLine("Confidence", scoop.confidence)
            }
            Button(scoopReview == nil ? "Record Full-Text Review…" : "Edit Full-Text Review…") { reviewSheet = true }
                .disabled(store.library.profile.projects.isEmpty || (!inspected && scoopReview == nil))
            if !inspected && scoopReview == nil && !store.library.profile.projects.isEmpty {
                textBlock("Open the PDF to record a result-level review.")
            }
        }
    }

    private func reviewLine(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(title: title)
            textBlock(detail)
        }
    }

    private func textBlock(_ text: String) -> some View {
        Text(text).font(desk.body()).lineSpacing(4).foregroundStyle(desk.ink)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

private struct BibTeXPreview: View {
    let paper: Paper
    let store: MonitorStore
    @Environment(\.desk) private var desk
    @State private var resolved: BibTeXEntry?

    var body: some View {
        let fetched = store.library.bibTeX?[paper.evidenceKey] ?? resolved
        let entry = fetched ?? BibTeX.local(paper)
        let copied = store.copiedBibTeX?.key == paper.evidenceKey && store.copiedBibTeX?.source == entry.source
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SectionLabel(title: "BibTeX")
                Text(entry.source.rawValue).font(.caption).foregroundStyle(desk.secondary)
                if fetched == nil {
                    ProgressView().controlSize(.mini).accessibilityLabel("Looking up BibTeX")
                }
                Spacer()
                Button { store.copyBibTeX(entry, for: paper) } label: {
                    Label(copied ? "Copied" : "Copy BibTeX", systemImage: copied ? "checkmark" : "doc.on.doc")
                }.controlSize(.small)
            }
            Text(verbatim: entry.text)
                .font(desk.metadata(12)).foregroundStyle(desk.ink)
                .lineSpacing(3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(desk.canvas, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(desk.border))
        }
        .task {
            guard store.library.bibTeX?[paper.evidenceKey] == nil else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            let entry = await store.bibTeX(for: paper)
            if !Task.isCancelled { resolved = entry }
        }
    }
}

private struct CitationEditor: View {
    let paper: Paper
    let store: MonitorStore
    let bibliography: Bibliography?
    let review: CitationReview?
    @Environment(\.dismiss) private var dismiss
    @State private var workID: Int?
    @State private var passage = ""
    @State private var priorResult = ""
    @State private var verified = false

    private var candidates: [Publication] {
        let works = store.library.publications.filter { work in
            !work.arxiv.contains(paper.id) && (paper.date.isEmpty || (work.date ?? "") <= paper.date)
        }
        let ordered = CitationIndex(publications: works).assess(paper, bibliography: nil, review: nil).publications.map(\.id)
        return works.filter { work in
            let check = CitationIndex(publications: [work]).assess(paper, bibliography: bibliography, review: nil)
            return check.level != .alreadyCites
        }.sorted { lhs, rhs in
            let left = ordered.firstIndex(of: lhs.id) ?? Int.max
            let right = ordered.firstIndex(of: rhs.id) ?? Int.max
            return left == right ? lhs.title < rhs.title : left < right
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Citation review").font(.title2)
            Picker("Relevant prior publication", selection: $workID) {
                Text("Choose a publication").tag(Int?.none)
                ForEach(candidates) { work in Text(work.title).tag(Optional(work.id)) }
            }
            if let work = candidates.first(where: { $0.id == workID }), !work.summary.isEmpty {
                ScrollView { Text(work.summary).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 82)
            }
            TextField("Claim or section in the new paper", text: $passage, axis: .vertical).lineLimit(2...4)
            TextField("Specific prior result the authors should cite", text: $priorResult, axis: .vertical).lineLimit(2...4)
            Toggle("I checked the full text and confirmed the bibliography omission.", isOn: $verified)
            HStack {
                if review != nil { Button("Remove Review", role: .destructive) { store.saveCitation(nil, paper: paper); dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Strong Case") {
                    if let workID {
                        store.saveCitation(CitationReview(workID: workID, passage: collapse(passage), priorResult: collapse(priorResult)), paper: paper)
                        dismiss()
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(workID == nil || !candidates.contains { $0.id == workID } || !verified ||
                              collapse(passage).isEmpty || collapse(priorResult).isEmpty)
            }
        }
        .padding(22).frame(width: 540)
        .onAppear {
            workID = review?.workID ?? candidates.first?.id
            passage = review?.passage ?? ""
            priorResult = review?.priorResult ?? ""
            verified = review != nil
        }
    }
}

private struct ScoopEditor: View {
    let paper: Paper
    let store: MonitorStore
    let assessment: ScoopAssessment?
    let review: ScoopReview?
    @Environment(\.dismiss) private var dismiss
    @State private var project = ""
    @State private var level: ScoopLevel = .medium
    @State private var overlap = ""
    @State private var difference = ""
    @State private var next = ""
    @State private var confidence = "Medium"
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scooping review").font(.title2)
            Picker("Project", selection: $project) {
                Text("Choose a project").tag("")
                ForEach(store.library.profile.projects) { project in Text(project.title).tag(project.title) }
            }
            if let selected = store.library.profile.projects.first(where: { $0.title == project }) {
                Text(selected.outcome).font(.callout).foregroundStyle(.secondary)
            }
            Picker("Probability", selection: $level) {
                ForEach(ScoopLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            TextField("Exact shared question or result", text: $overlap, axis: .vertical).lineLimit(2...3)
            TextField("Material differences", text: $difference, axis: .vertical).lineLimit(2...3)
            TextField("Remaining novelty or next priority", text: $next, axis: .vertical).lineLimit(2...3)
            Picker("Confidence", selection: $confidence) { ForEach(["Low", "Medium", "High"], id: \.self) { Text($0) } }
            Toggle("I compared the planned result with evidence in the full paper.", isOn: $confirmed)
            HStack {
                if review != nil { Button("Remove Review", role: .destructive) { store.saveScoop(nil, paper: paper); dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Review") {
                    store.saveScoop(ScoopReview(project: project, level: level, overlap: collapse(overlap),
                                               difference: collapse(difference), nextStep: collapse(next), confidence: confidence), paper: paper)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(project.isEmpty || !confirmed || [overlap, difference, next].contains { collapse($0).isEmpty })
            }
        }
        .padding(22).frame(width: 530)
        .onAppear {
            project = review?.project ?? assessment?.project?.title ?? store.library.profile.projects.first?.title ?? ""
            level = review?.level ?? assessment?.level ?? .unclear
            overlap = review?.overlap ?? ""
            difference = review?.difference ?? ""
            next = review?.nextStep ?? ""
            confidence = review?.confidence ?? "Medium"
            confirmed = review != nil
        }
    }
}
