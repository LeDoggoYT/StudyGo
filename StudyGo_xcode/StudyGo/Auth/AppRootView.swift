import SwiftData
import SwiftUI

struct AppRootView: View {
    @State private var account = AccountStore()
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if account.profileLoading {
                ProgressView("Lernprofil laden …")
            } else if let identity = account.identity, account.profile.completed {
                LearnerWorkspace(identity: identity).id(identity)
            } else {
                OnboardingView()
            }
        }
        .environment(account)
        .preferredColorScheme(.light)
        .task { await refresh() }
        .onChange(of: phase) { _, value in if value == .active { Task { await refresh() } } }
    }
    private func refresh() async {
        await account.resumeAccount()
    }
}

private struct LearnerWorkspace: View {
    let identity: String
    @Environment(AccountStore.self) private var account
    @Environment(\.scenePhase) private var phase
    @State private var content = StudyContentStore()
    @State private var loading = true
    @State private var container: ModelContainer?
    @State private var failure: String?
    var body: some View {
        Group {
            if let container, !loading { ContentView().modelContainer(container).environment(content) }
            else if let failure {
                VStack(spacing: 16) {
                    Text("Lerninhalte konnten nicht geöffnet werden.").font(.headline)
                    Text(failure).font(.footnote)
                    Button("Erneut versuchen") { Task { await load() } }
                }.padding()
            } else { ProgressView("Lerninhalte laden …") }
        }.task { await load() }
        .onChange(of: phase) { _, value in
            if value == .active, !loading { Task { await content.reload() } }
        }
        .onDisappear { content.stop() }
    }
    private func load() async {
        loading = true
        defer { loading = false }
        do {
            if identity == "local" {
                // Preserve the pre-existing local SwiftData store.
                container = try ModelContainer(for: StudyDeck.self, StudyDay.self)
            } else {
                let safeID = identity.filter { $0.isLetter || $0.isNumber || $0 == "-" }
                let dir = URL.applicationSupportDirectory.appending(path: "Accounts", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let config = ModelConfiguration(url: dir.appending(path: "\(safeID).store"))
                container = try ModelContainer(for: StudyDeck.self, StudyDay.self, configurations: config)
            }
            if let container {
                content.configure(context: container.mainContext, account: account, identity: identity)
                await content.reload()
            }
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}
