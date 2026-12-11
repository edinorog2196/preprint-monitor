import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import MonitorCore

struct MonitorSettings: View {
    private struct TopicDraft: Equatable {
        var name = ""
        var strong = ""
        var related = ""
        var isMethod = false

        init() {}
        init(_ topic: ReadingTopic) {
            name = topic.name
            strong = topic.strong.joined(separator: "; ")
            related = topic.related.joined(separator: "; ")
            isMethod = topic.isMethod
        }

        var topic: ReadingTopic {
            ReadingTopic(name: collapse(name), strong: split(strong), related: split(related), isMethod: isMethod)
        }

        private func split(_ input: String) -> [String] {
            input.split(separator: ";").map { collapse(String($0)) }.filter { !$0.isEmpty }
        }
    }

    let store: MonitorStore
    @Binding var appearance: AppearancePreferences
    @Environment(\.desk) private var desk
    @State private var auto = true
    @State private var model = ""
    @State private var profile = PrivateProfile()
    @State private var feedCodes = ""
    @State private var author = ""
    @State private var topicDrafts: [TopicDraft] = []
    @State private var selectedTopic: Int?
    @State private var selection: UUID?
    @State private var showingOverview = false
    @State private var status: String?
    @State private var problem: String?

    private var dirty: Bool {
        auto != store.library.autoRefresh || model != store.library.ollamaModel || profile != store.library.profile ||
            feedCodes != store.categories.joined(separator: ", ") || author != (store.inspireAuthor.map { String($0.id) } ?? "") ||
            topicDrafts != store.topics.map(TopicDraft.init)
    }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            interests.tabItem { Label("Feeds & Interests", systemImage: "line.3.horizontal.decrease") }
            projects.tabItem { Label("Research Projects", systemImage: "scope") }
            AppearanceSettings(appearance: $appearance).tabItem { Label("Appearance", systemImage: "paintbrush") }
        }
        .padding(.top, 6).frame(width: 615, height: 510)
        .onAppear {
            auto = store.library.autoRefresh
            model = store.library.ollamaModel
            profile = store.library.profile
            feedCodes = store.categories.joined(separator: ", ")
            topicDrafts = store.topics.map(TopicDraft.init)
            selectedTopic = topicDrafts.indices.first
            author = store.inspireAuthor.map { String($0.id) } ?? ""
            selection = profile.projects.first?.id
        }
        .sheet(isPresented: $showingOverview) {
            VStack(alignment: .leading, spacing: 9) {
                Text(profile.overviewName).font(.headline)
                ScrollView {
                    Text(profile.overview).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack { Spacer(); Button("Done") { showingOverview = false }.keyboardShortcut(.defaultAction) }
            }.padding(17).frame(width: 620, height: 490)
        }
        .alert("Settings", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private var general: some View {
        VStack {
            Form {
                Section("arXiv") {
                    Toggle("Refresh at 8 a.m. on weekdays while \(monitorAppName) is open", isOn: $auto)
                    Text("The schedule follows this Mac’s local time zone. Open the app later to catch up.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Offline storage") {
                    Text(store.offlineDirectory.path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        Button("Choose Folder…", action: chooseFolder)
                        Button("Show in Finder") { NSWorkspace.shared.open(store.offlineDirectory) }
                            .disabled(!FileManager.default.fileExists(atPath: store.offlineDirectory.path))
                    }
                }
                Section("Citation profile") {
                    TextField("INSPIRE author ID or URL", text: $author, prompt: Text("Optional"))
                    if let profile = store.inspireAuthor {
                        Link("Open INSPIRE author profile", destination: profile.url)
                    }
                    HStack {
                        Text("\(store.library.publications.count) publications")
                        if store.syncingProfile { ProgressView().controlSize(.small) }
                        Button("Sync") { Task { await store.syncProfile(); if let error = store.error { problem = error; store.clearError() } } }
                            .disabled(store.syncingProfile || store.inspireAuthor == nil ||
                                      InspireAuthor(author) != store.inspireAuthor)
                    }
                }
                Section("Optional local model") {
                    TextField("Installed Ollama model tag", text: $model, prompt: Text("Leave blank to disable"))
                    Text("An explicit Analyze Abstract action sends the paper title and abstract to Ollama on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Data sources") {
                    Text("Thank you to arXiv for use of its open access interoperability. This product was not reviewed or approved by, nor does it necessarily express or reflect the policies or opinions of, arXiv.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
            footer
        }
    }

    private var interests: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("arXiv categories").font(.headline)
                Spacer()
                Link("Category list", destination: URL(string: "https://arxiv.org/category_taxonomy")!)
            }
            TextField("Category codes", text: $feedCodes, prompt: Text("cs.AI, stat.ML, math.OC"))
            Text("Enter one or more category codes separated by commas. Leave blank to pause the feed.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("Reading interests").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 5) {
                    List(selection: $selectedTopic) {
                        ForEach(topicDrafts.indices, id: \.self) { index in
                            Text(topicDrafts[index].name.isEmpty ? "Untitled interest" : topicDrafts[index].name).tag(index)
                        }
                    }.frame(width: 170)
                    HStack {
                        Button {
                            topicDrafts.append(TopicDraft())
                            selectedTopic = topicDrafts.indices.last
                        } label: { Image(systemName: "plus") }.accessibilityLabel("Add interest")
                        Button {
                            guard let index = selectedTopic else { return }
                            topicDrafts.remove(at: index)
                            selectedTopic = topicDrafts.indices.first
                        } label: { Image(systemName: "minus") }.disabled(selectedTopic == nil)
                            .accessibilityLabel("Remove interest")
                        Spacer()
                    }
                }
                if let index = selectedTopic, topicDrafts.indices.contains(index) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Interest name", text: $topicDrafts[index].name)
                        TextField("Strong phrases", text: $topicDrafts[index].strong, axis: .vertical).lineLimit(2...4)
                        TextField("Related phrases", text: $topicDrafts[index].related, axis: .vertical).lineLimit(2...4)
                        Toggle("This interest describes a method", isOn: $topicDrafts[index].isMethod)
                        Text("Use semicolons between phrases. Strong phrases can trigger Direct or Method. Related phrases can trigger Adjacent.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    EmptyPanel(icon: "text.magnifyingglass", title: "Add an interest",
                               detail: "Choose the phrases you want the local ranking to look for.")
                }
            }
            footer
        }.padding(15)
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Private research profile").font(.title2)
            Text("Project screening runs on this Mac. Give each field a few semicolon-separated terms that distinguish the planned result.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Import Overview…", action: chooseOverview)
                if !profile.overview.isEmpty { Button("View Overview") { showingOverview = true } }
                if let path = profile.overviewPath {
                    Button("Reload Overview") { importOverview(URL(fileURLWithPath: path)) }
                }
            }
            if !profile.overviewName.isEmpty { Text(profile.overviewName).font(.caption).foregroundStyle(.secondary) }
            if profile.overviewNeedsReview == true {
                HStack {
                    Text("The linked overview changed. Review the project terms.").font(.caption).foregroundStyle(desk.ochre)
                    Button("Mark Reviewed") { profile.overviewNeedsReview = false }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 5) {
                    List(selection: $selection) {
                        ForEach(profile.projects) { project in
                            Text(project.title.isEmpty ? "Untitled project" : project.title).tag(project.id)
                        }
                    }.frame(width: 170)
                    HStack {
                        Button {
                            let project = ResearchProject()
                            profile.projects.append(project)
                            selection = project.id
                        } label: { Image(systemName: "plus") }.help("Add project").accessibilityLabel("Add project")
                        Button {
                            profile.projects.removeAll { $0.id == selection }
                            selection = profile.projects.first?.id
                        } label: { Image(systemName: "minus") }.disabled(selection == nil).help("Remove project").accessibilityLabel("Remove project")
                        Spacer()
                    }
                }
                if let index = profile.projects.firstIndex(where: { $0.id == selection }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Project title", text: editProject(index, \.title))
                            TextField("Planned result", text: editProject(index, \.outcome), axis: .vertical).lineLimit(2...5)
                            TextField("System terms", text: editProject(index, \.system))
                            TextField("Mechanism terms", text: editProject(index, \.mechanism))
                            TextField("Deliverable terms", text: editProject(index, \.deliverable))
                        }.padding(.trailing, 3)
                    }
                } else {
                    EmptyPanel(icon: "scope", title: "Add a project", detail: "Track overlap with a specific planned result.")
                }
            }
            footer
        }.padding(15)
    }

    private var footer: some View {
        HStack {
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button("Apply") { save() }.disabled(!dirty).keyboardShortcut(.defaultAction)
        }.padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func editProject(_ index: Int, _ key: WritableKeyPath<ResearchProject, String>) -> Binding<String> {
        Binding(get: { profile.projects.indices.contains(index) ? profile.projects[index][keyPath: key] : "" },
                set: { if profile.projects.indices.contains(index) { profile.projects[index][keyPath: key] = $0 } })
    }

    private func save() {
        let titles = profile.projects.map { collapse($0.title) }
        guard !titles.contains(""), Set(titles.map { $0.lowercased() }).count == titles.count,
              profile.projects.allSatisfy({ !collapse($0.outcome).isEmpty }) else {
            problem = "Each project needs a unique title and a planned result."
            return
        }
        guard !model.lowercased().contains("cloud") else {
            problem = "Choose an installed local Ollama model tag."
            return
        }
        var seen: Set<String> = []
        let categories = feedCodes.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init).filter { seen.insert($0).inserted }
        guard categories.allSatisfy(ArxivCategory.isValid) else {
            problem = "Enter arXiv category codes such as cs.AI or cond-mat.stat-mech."
            return
        }
        let topics = topicDrafts.map(\.topic)
        guard Set(topics.map { $0.name.lowercased() }).count == topics.count,
              topics.allSatisfy({ !$0.name.isEmpty && (!$0.strong.isEmpty || !$0.related.isEmpty) }) else {
            problem = "Each interest needs a unique name and at least one strong or related phrase."
            return
        }
        let authorID = InspireAuthor(author)
        guard collapse(author).isEmpty || authorID != nil else {
            problem = "Enter an INSPIRE author ID or an https://inspirehep.net/authors/ link."
            return
        }
        store.setSettings(auto: auto, model: model, profile: profile, categories: categories, topics: topics, author: authorID)
        feedCodes = categories.joined(separator: ", ")
        topicDrafts = topics.map(TopicDraft.init)
        author = authorID.map { String($0.id) } ?? ""
        model = store.library.ollamaModel
        status = "Settings saved"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Folder"
        if panel.runModal() == .OK, let url = panel.url { store.chooseFolder(url) }
    }

    private func chooseOverview() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .pdf, .json, UTType(filenameExtension: "tex") ?? .plainText]
        panel.prompt = "Import"
        if panel.runModal() == .OK, let url = panel.url { importOverview(url) }
    }

    private func importOverview(_ url: URL) {
        do {
            if url.pathExtension.lowercased() == "json" {
                profile = try JSONDecoder().decode(PrivateProfile.self, from: Data(contentsOf: url))
                selection = profile.projects.first?.id
            } else {
                let text: String
                if url.pathExtension.lowercased() == "pdf" {
                    guard let extracted = PDFDocument(url: url)?.string, !collapse(extracted).isEmpty else {
                        throw MonitorError.invalid("This PDF has no extractable text.")
                    }
                    text = extracted
                } else {
                    text = try String(contentsOf: url, encoding: .utf8)
                    guard !collapse(text).isEmpty else { throw MonitorError.invalid("The overview has no text.") }
                }
                profile.overview = text
                profile.overviewPath = url.path
                profile.overviewName = url.lastPathComponent
                let latexProjects = groups(#"(?is)\\subsection\{(?:\\textcolor\{[^}]+\}\{)?(Project\s+\d+\s*:[^}]+)\}\}?(.*?)(?=\\subsection\{|\z)"#, text)
                for match in latexProjects {
                    let title = collapse(match[1])
                    if !profile.projects.contains(where: { $0.title == title }) {
                        var project = ResearchProject()
                        project.title = title
                        project.outcome = groups(#"(?is)The minimum outcome is ([^}]+)"#, match[2]).first.map { collapse($0[1]) } ?? ""
                        profile.projects.append(project)
                    }
                }
                if selection == nil { selection = profile.projects.first?.id }
            }
            status = "Overview loaded. Apply to save."
        } catch { problem = error.localizedDescription }
    }
}
