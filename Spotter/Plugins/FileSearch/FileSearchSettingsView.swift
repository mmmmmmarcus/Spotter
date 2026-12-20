import SwiftUI

struct FileSearchSettingsView: View {
    @ObservedObject private var indexer = AppCore.shared.fileIndexer

    var body: some View {
        SettingsPane(title: "File Search") {
            Section("Index") {
                SettingsRow(title: "Filename Index", subtitle: status) {
                    Button(indexer.hasIndex ? "Rebuild Index" : "Build Index") { indexer.rebuild() }
                        .disabled(isBusy)
                }
            }
            // The lines are the plugin's privacy boundary, not a description of a control: what Spotter indexes, what it never enters, and where the index lives.
            Section("What Is Searched") {
                SettingsRow(
                    title: "Your Home Folder",
                    subtitle:
                        "Visible folders and files in your home folder, iCloud Drive, and any cloud providers you have installed."
                ) { EmptyView() }
                SettingsRow(
                    title: "Never Indexed",
                    subtitle:
                        "~/Library, hidden files, apps, the inside of packages, and build folders such as node_modules, DerivedData, build, dist, target and Pods."
                ) { EmptyView() }
                SettingsRow(
                    title: "Filenames Only",
                    subtitle:
                        "File contents are never read. The index stays on this Mac, follows changes as they happen, and is never synced or sent anywhere."
                ) { EmptyView() }
                SettingsRow(
                    title: "Folder Access",
                    subtitle:
                        "macOS asks before Spotter lists protected folders such as Desktop, Documents and Downloads. A folder you decline is skipped until you allow it in Privacy & Security and rebuild."
                ) { EmptyView() }
            }
        }
    }

    private var isBusy: Bool {
        switch indexer.status {
        case .building, .loading: true
        case .idle, .ready, .failed: false
        }
    }

    private var status: String {
        switch indexer.status {
        case .idle:
            return "Not built yet. It builds the first time you search files."
        case .loading:
            return "Loading…"
        case .building(let items):
            return "Indexing… \(items.formatted()) found"
        case .ready(let items, let builtAt):
            let stamp = builtAt.formatted(date: .abbreviated, time: .shortened)
            return "\(items.formatted()) items · built \(stamp)"
        case .failed:
            return "Spotter couldn't read the folders it indexes."
        }
    }
}
