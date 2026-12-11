import AppKit
import PDFKit
import SwiftUI
import MonitorCore

struct ReaderRequest: Identifiable {
    let id = UUID()
    let paper: Paper
    let file: URL?
}

struct PaperReader: View {
    let request: ReaderRequest
    let store: MonitorStore
    let close: () -> Void
    @Environment(\.desk) private var desk
    @State private var controller = PDFController()
    @State private var failure: String?
    @State private var url: URL?
    @State private var query = ""
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(action: close) { Label("Paper details", systemImage: "chevron.left") }
                    Spacer()
                    Text(request.file == nil ? request.paper.versionedID : "Offline copy")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(desk.secondary)
                }
                PaperTitle(text: request.paper.title, size: 17, weight: .semibold)
                    .lineLimit(2).foregroundStyle(desk.ink)
                if url != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { paging; findBox; zoomButtons }
                        HStack(spacing: 7) { paging; Spacer(); zoomButtons }
                    }
                }
            }.padding(12)
            Divider()
            if let failure {
                VStack(spacing: 10) {
                    EmptyPanel(icon: "doc.badge.ellipsis", title: "Unable to open PDF", detail: failure)
                        .frame(maxHeight: 130)
                    Button("Retry") { attempt += 1 }
                    if let file = store.offlineURLs(request.paper.id).first {
                        Button("Open Saved Copy") { load(file, inspection: false) }
                    }
                }.frame(maxHeight: .infinity)
            } else if url != nil {
                PDFSurface(controller: controller)
            } else {
                ProgressView("Opening PDF…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .controlSize(.small)
        .background(desk.paper)
        .task(id: attempt) {
            failure = nil
            url = nil
            do {
                if let offline = request.file {
                    let current = request.paper.version != nil ? request.paper.versionedID : request.paper.evidenceKey
                    let matches = offline.lastPathComponent == current.replacingOccurrences(of: "/", with: "-") + ".pdf"
                    load(offline, inspection: matches)
                } else {
                    let current = try await store.pdf(for: request.paper)
                    try Task.checkCancellation()
                    load(current, inspection: true)
                }
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }

    private var paging: some View {
        HStack(spacing: 4) {
            Button { controller.view.goToPreviousPage(nil); controller.updatePage() } label: {
                Image(systemName: "chevron.up")
            }.help("Previous page").accessibilityLabel("Previous page")
            Button { controller.view.goToNextPage(nil); controller.updatePage() } label: {
                Image(systemName: "chevron.down")
            }.help("Next page").accessibilityLabel("Next page")
            Text("\(controller.page) / \(controller.count)")
                .font(.system(.caption, design: .monospaced)).foregroundStyle(desk.secondary)
                .fixedSize()
        }
    }

    private var findBox: some View {
        HStack(spacing: 4) {
            TextField("Find in PDF", text: $query).textFieldStyle(.roundedBorder)
                .onSubmit { controller.find(query) }
            Button { controller.find(query) } label: { Image(systemName: "magnifyingglass") }
                .help("Find next").accessibilityLabel("Find next")
            if let result = controller.searchStatus {
                Text(result).font(.caption2).foregroundStyle(desk.secondary).fixedSize()
            }
        }
    }

    private var zoomButtons: some View {
        HStack(spacing: 4) {
            Button { controller.view.zoomOut(nil) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Zoom out").accessibilityLabel("Zoom out")
            Button { controller.view.zoomIn(nil) } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Zoom in").accessibilityLabel("Zoom in")
            Button { controller.view.autoScales = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help("Fit PDF").accessibilityLabel("Fit PDF")
        }
    }

    private func load(_ file: URL, inspection: Bool) {
        guard let pdf = PDFDocument(url: file), pdf.pageCount > 0 else {
            failure = "The file could not be opened as a PDF."
            return
        }
        controller.view.document = pdf
        controller.view.autoScales = true
        controller.updatePage()
        failure = nil
        url = file
        if inspection { store.notePDFInspection(request.paper); if !store.library.seen.contains(request.paper.id) { store.toggleSeen(request.paper) } }
    }
}

@MainActor @Observable
private final class PDFController {
    @ObservationIgnored let view = PDFView()
    private(set) var page = 1
    private(set) var count = 0
    private(set) var searchStatus: String?
    private var lastQuery = ""
    private var matches: [PDFSelection] = []
    private var matchIndex = 0

    init() {
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
    }

    func updatePage() {
        guard let document = view.document else { return }
        count = document.pageCount
        if let current = view.currentPage { page = document.index(for: current) + 1 }
    }

    func find(_ text: String) {
        let query = collapse(text)
        guard !query.isEmpty, let document = view.document else { searchStatus = nil; return }
        if query != lastQuery {
            matches = document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            lastQuery = query
            matchIndex = 0
        } else if !matches.isEmpty { matchIndex = (matchIndex + 1) % matches.count }
        guard !matches.isEmpty else { searchStatus = "None"; return }
        let match = matches[matchIndex]
        view.setCurrentSelection(match, animate: true)
        view.go(to: match)
        updatePage()
        searchStatus = "\(matchIndex + 1)/\(matches.count)"
    }
}

private struct PDFSurface: NSViewRepresentable {
    let controller: PDFController
    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeNSView(context: Context) -> PDFView { controller.view }
    func updateNSView(_ nsView: PDFView, context: Context) {}

    final class Coordinator: NSObject {
        let controller: PDFController

        init(controller: PDFController) {
            self.controller = controller
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                                                   name: .PDFViewPageChanged, object: controller.view)
        }

        @objc private func pageChanged() {
            Task { @MainActor in controller.updatePage() }
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
