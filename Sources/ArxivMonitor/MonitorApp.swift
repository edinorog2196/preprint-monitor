import AppKit
import SwiftUI
import MonitorCore

let monitorAppName = MonitorEdition.name

@main
struct MonitorApp: App {
    @AppStorage("PaperMonitor.appearance") private var savedAppearance = Data()
    @State private var store = MonitorStore(root: MonitorEdition.testLibraryURL)

    private var appearance: Binding<AppearancePreferences> {
        Binding(
            get: {
                (try? JSONDecoder().decode(AppearancePreferences.self, from: savedAppearance))
                    ?? MonitorEdition.defaultAppearance
            },
            set: { updated in
                if let data = try? JSONEncoder().encode(updated) { savedAppearance = data }
            }
        )
    }

    var body: some Scene {
        WindowGroup(monitorAppName) {
            MonitorWindow(store: store)
                .monitorAppearance(appearance.wrappedValue)
                .frame(minWidth: 970, minHeight: 610)
        }
        .defaultSize(width: 1320, height: 820)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh arXiv") { Task { await store.refresh() } }.keyboardShortcut("r").disabled(store.categories.isEmpty)
                Button("Catch Up on Recent Releases") { Task { await store.refresh(includeRecent: true) } }
                    .disabled(store.categories.isEmpty)
            }
            CommandMenu("Appearance") {
                Picker("Mode", selection: appearance.mode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
            }
        }
        Settings {
            MonitorSettings(store: store, appearance: appearance)
                .monitorAppearance(appearance.wrappedValue)
        }
    }
}

struct Chip: View {
    let title: String
    var color: Color? = nil
    @Environment(\.desk) private var desk

    var body: some View {
        let foreground = color ?? desk.accent
        Text(title)
            .font(desk.metadata(10, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(foreground.opacity(0.10), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct SectionLabel: View {
    let title: String
    @Environment(\.desk) private var desk
    var body: some View {
        Text(title.uppercased())
            .font(desk.metadata(10, weight: .bold)).tracking(1.05)
            .foregroundStyle(desk.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct EmptyPanel: View {
    @Environment(\.desk) private var desk
    let icon: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 29, weight: .light)).foregroundStyle(desk.accent)
            Text(title).font(desk.heading(25)).foregroundStyle(desk.ink)
            Text(detail).font(desk.body()).foregroundStyle(desk.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
        }
        .padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
