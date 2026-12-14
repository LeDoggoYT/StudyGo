import SwiftUI

struct ProfileView: View {
    @Environment(AccountStore.self) private var account
    @Environment(StudyContentStore.self) private var content
    @State private var importing = false
    @State private var draft = LearnerProfile()
    @State private var logout = false
    @State private var saved = false
    let onboarding: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    Image(.studygoLogo).resizable().frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Profil").font(StudyStyle.font(30))
                        Text(account.email).font(StudyStyle.font(13, bold: false)).foregroundStyle(StudyStyle.muted)
                    }
                }
                Text("Einstellungen").font(StudyStyle.font(22))
                VStack(alignment: .leading, spacing: 12) {
                    Text("Vorname").font(StudyStyle.font(15))
                    TextField("Dein Vorname", text: $draft.name).modifier(StudyInput())
                        .onChange(of: draft.name) { _, value in draft.name = String(value.prefix(50)); saved = false }
                }
                GoalControls(days: $draft.days, minutes: $draft.minutes)
                Text("Deine Fächer").font(StudyStyle.font(22))
                SubjectPicker(selection: $draft.subjects)
                Button {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    account.saveProfile(draft)
                    saved = true
                } label: { Text(saved ? "Gespeichert ✓" : "Änderungen speichern") }.buttonStyle(StudyPrimaryStyle())
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.subjects.isEmpty)
                Text(account.local ? "Deine Einstellungen und Lerninhalte werden auf diesem Gerät gespeichert." : "Dein Lernprofil, deine Decks, Lernkarten und dein Fortschritt werden in deinem Konto gespeichert. Zum Speichern von Lerninhalten brauchst du eine Verbindung.")
                    .font(StudyStyle.font(13, bold: false)).foregroundStyle(StudyStyle.muted)
                if let syncError = account.profileSyncError {
                    Text(syncError).font(.footnote).foregroundStyle(StudyStyle.muted)
                    Button("Synchronisation erneut versuchen") { Task { await account.synchronizeProfile() } }
                        .disabled(account.profileSyncing)
                } else if account.profileSyncing {
                    ProgressView("Lernprofil synchronisieren …").font(.footnote)
                }
                if !account.local {
                    Button("Kontodaten aktualisieren") { Task { await content.reload() } }.disabled(content.busy)
                    Button("Gastdaten in dieses Konto übernehmen") { importing = true }.disabled(content.busy)
                    Text("Die Übernahme kopiert die auf diesem Gerät vorhandenen Gast-Decks und Lerntage in das angemeldete Konto. Die Originale bleiben erhalten.").font(.footnote).foregroundStyle(StudyStyle.muted)
                }
                Divider()
                Button(role: .destructive) { logout = true } label: {
                    Label("Ausloggen", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(StudyStyle.font(17)).frame(maxWidth: .infinity).padding(18)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                }.buttonStyle(.plain).foregroundStyle(.red).disabled(account.busy)
                if let error = account.error { Text(error).font(.footnote).foregroundStyle(.red) }
            }.padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .confirmationDialog("Gastdaten in dieses Konto übernehmen?", isPresented: $importing, titleVisibility: .visible) {
            Button("In mein Konto übernehmen") { Task { await content.importGuestData() } }
            Button("Abbrechen", role: .cancel) {}
        }
        .onAppear { draft = account.profile }
        .onChange(of: draft.days) { _, _ in saved = false }
        .onChange(of: draft.minutes) { _, _ in saved = false }
        .onChange(of: draft.subjects) { _, _ in saved = false }
        .confirmationDialog("Aus StudyGo ausloggen?", isPresented: $logout, titleVisibility: .visible) {
            Button("Ausloggen", role: .destructive) { account.perform { try await account.signOut() } }
            Button("Abbrechen", role: .cancel) { }
        } message: { Text(account.local ? "Deine Gast-Lerninhalte bleiben auf diesem Gerät. Nicht gespeicherte Profiländerungen werden verworfen." : "Deine gespeicherten Lerninhalte bleiben in deinem Konto. Nicht gespeicherte Profiländerungen werden verworfen.") }
    }
}
