import SwiftUI

enum StudyStyle {
    static let ink = Color(red: 14/255, green: 47/255, blue: 39/255)
    static let muted = Color(red: 73/255, green: 98/255, blue: 90/255)
    static let canvas = Color(red: 247/255, green: 250/255, blue: 248/255)
    static let mint = Color(red: 218/255, green: 245/255, blue: 235/255)
    static let purple = Color(red: 97/255, green: 87/255, blue: 206/255)
    static func font(_ size: CGFloat, bold: Bool = true) -> Font { .custom(bold ? "Inter-Bold" : "Inter-Regular", size: size) }
}

struct Subject: Identifiable {
    let id: String
    let icon: String
    static let all: [Subject] = [
        .init(id: "Mathe", icon: "calculator"), .init(id: "Englisch", icon: "character.bubble"),
        .init(id: "Französisch", icon: "bubble.left"), .init(id: "Deutsch", icon: "book"),
        .init(id: "Biologie", icon: "leaf"), .init(id: "Geschichte", icon: "building.columns"),
        .init(id: "Geografie", icon: "globe.europe.africa"), .init(id: "Physik", icon: "atom"),
        .init(id: "Chemie", icon: "flask")
    ]
}

struct StudyPrimaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(StudyStyle.font(18)).frame(maxWidth: .infinity).padding(.vertical, 18)
            .foregroundStyle(enabled ? .white : StudyStyle.muted)
            .background(enabled ? Color.accentColor : Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 19))
            .shadow(color: enabled ? Color(red: 0, green: 0.28, blue: 0.20) : .clear, radius: 0, y: configuration.isPressed ? 0 : 4)
            .offset(y: configuration.isPressed ? 3 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct FinoView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false
    var body: some View {
        Image("Fino").resizable().scaledToFit().accessibilityHidden(true)
            .offset(y: floating && !reduceMotion ? -6 : 0)
            .onAppear { floating = !reduceMotion }
            .animation(reduceMotion ? nil : .easeInOut(duration: 2).repeatForever(autoreverses: true), value: floating)
    }
}

struct SubjectPicker: View {
    @Binding var selection: Set<String>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
            ForEach(Subject.all) { subject in
                let selected = selection.contains(subject.id)
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65)) {
                        if selected { selection.remove(subject.id) } else { selection.insert(subject.id) }
                    }
                } label: {
                    VStack(spacing: 12) {
                        Image(systemName: subject.icon).font(.system(size: 30, weight: .medium)).foregroundStyle(StudyStyle.purple)
                        Text(subject.id).font(StudyStyle.font(13)).minimumScaleFactor(0.7).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).frame(minHeight: 106)
                    .foregroundStyle(StudyStyle.ink)
                    .background(selected ? StudyStyle.mint : .white, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(selected ? Color.accentColor : Color.gray.opacity(0.2), lineWidth: selected ? 2.5 : 1.5))
                    .overlay(alignment: .topTrailing) {
                        if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).padding(7).transition(.scale.combined(with: .opacity)) }
                    }
                    .shadow(color: selected ? Color.accentColor : Color.gray.opacity(0.2), radius: 0, y: 3)
                }.buttonStyle(.plain)
                    .accessibilityLabel(subject.id).accessibilityValue(selected ? "Ausgewählt" : "Nicht ausgewählt")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

struct GoalControls: View {
    @Binding var days: Int
    @Binding var minutes: Int
    static let durations = [5, 10, 15, 20, 30, 45, 60]
    var body: some View {
        VStack(spacing: 18) {
            GoalSlider(title: "Pro Woche", icon: "calendar", values: Array(1...7), value: $days, suffix: days == 1 ? "Tag" : "Tage", color: .accentColor)
            GoalSlider(title: "Pro Lerntag", icon: "timer", values: Self.durations, value: $minutes, suffix: "Min.", color: StudyStyle.purple)
            Label("\(days * minutes) Minuten pro Woche", systemImage: "sparkles")
                .font(StudyStyle.font(15)).foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity).padding(18).background(StudyStyle.mint, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}

struct GoalSlider: View {
    let title: String
    let icon: String
    let values: [Int]
    @Binding var value: Int
    let suffix: String
    let color: Color
    private var index: Binding<Double> {
        Binding(get: { Double(values.firstIndex(of: value) ?? 0) }, set: { value = values[max(0, min(values.count - 1, Int($0.rounded())))] })
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Label(title, systemImage: icon).font(StudyStyle.font(16))
                Spacer()
                Text("\(value) \(suffix)").font(StudyStyle.font(17)).foregroundStyle(color)
                    .padding(.horizontal, 13).padding(.vertical, 9).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
            }
            Slider(value: index, in: 0...Double(values.count - 1), step: 1).tint(color)
                .accessibilityLabel(title).accessibilityValue("\(value) \(suffix)")
            HStack(spacing: 0) {
                ForEach(values, id: \.self) { number in
                    Button { value = number } label: {
                        Text("\(number)").font(StudyStyle.font(12, bold: number == value)).frame(maxWidth: .infinity, minHeight: 30)
                    }.buttonStyle(.plain).foregroundStyle(number == value ? color : StudyStyle.muted)
                        .accessibilityLabel("\(number) \(suffix)")
                }
            }
        }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.gray.opacity(0.16), lineWidth: 1.5))
    }
}

struct OnboardingView: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var email = ""
    @State private var code = ""
    @State private var draft = LearnerProfile()
    @State private var resendAt = Date.distantPast
    @FocusState private var focused: Bool
    private var validEmail: Bool {
        let parts = email.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !email.contains(where: \.isWhitespace)
    }
    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var allowed: Bool {
        switch step { case 1: validEmail; case 2: (6...10).contains(code.count); case 3: !trimmedName.isEmpty; case 5: !draft.subjects.isEmpty; default: true }
    }
    var body: some View {
        VStack(spacing: 0) {
            if step > 0 { header }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }
                    .padding(24).frame(maxWidth: 450).frame(maxWidth: .infinity)
                    .id(step).transition(.opacity.combined(with: .offset(x: reduceMotion ? 0 : 16)))
            }.scrollDismissesKeyboard(.interactively)
            VStack(spacing: 14) {
                if step == 0 {
                    Button { move(1) } label: { Label("Mit E-Mail starten", systemImage: "arrow.right") }.buttonStyle(StudyPrimaryStyle())
                    Button { account.perform { try await account.signInWithGoogle() } } label: {
                        Text("Mit Google fortfahren").font(StudyStyle.font(17)).frame(maxWidth: .infinity).padding(18)
                            .background(.white, in: RoundedRectangle(cornerRadius: 19))
                            .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.gray.opacity(0.25)))
                    }.buttonStyle(.plain)
                    Button("Ohne Konto auf diesem Gerät starten") { account.startLocal() }.font(StudyStyle.font(13, bold: false))
                } else {
                    Button(action: advance) {
                        HStack { if account.busy { ProgressView().tint(.white) }; Text(buttonTitle); Image(systemName: "arrow.right") }
                    }.buttonStyle(StudyPrimaryStyle()).disabled(!allowed || account.busy)
                }
            }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24).frame(maxWidth: 450).frame(maxWidth: .infinity)
                .disabled(account.busy)
        }
        .background(StudyStyle.canvas.ignoresSafeArea()).foregroundStyle(StudyStyle.ink).tint(.accentColor)
        .onAppear { resume() }
        .onChange(of: account.identity) { _, _ in resume() }
        .alert("Anmeldung", isPresented: Binding(get: { account.error != nil }, set: { if !$0 { account.error = nil } })) {
            Button("OK") { account.error = nil }
        } message: { Text(account.error ?? "") }
        .overlay { if step == 0 && account.busy { ProgressView().padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
    }
    private var header: some View {
        HStack(spacing: 18) {
            Button { focused = false; move(step == 3 ? 0 : step - 1) } label: { Image(systemName: "arrow.left").font(.system(size: 22, weight: .semibold)).frame(width: 44, height: 44) }
                .accessibilityLabel("Zurück").disabled(account.busy || (step == 3 && account.identity != nil))
            if step >= 3 && step <= 5 {
                ProgressView(value: Double(step - 2), total: 3).tint(Color(red: 0.1, green: 0.75, blue: 0.58))
                Text("\(step - 2) / 3").font(StudyStyle.font(13)).foregroundStyle(StudyStyle.muted)
            } else { Spacer(); Text("StudyGo").font(StudyStyle.font(21)); Spacer() }
        }.padding(.horizontal, 16).padding(.top, 10).frame(maxWidth: 480)
    }
    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            HStack { Image(.studygoLogo).resizable().frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 12)); Text("StudyGo").font(StudyStyle.font(24)) }
            Text("DEIN LERNABENTEUER").font(StudyStyle.font(12)).foregroundStyle(Color.accentColor)
            FinoView().frame(height: 245).frame(maxWidth: .infinity).padding(.vertical, 12)
            title("Kleine Schritte.\nGrosses Können.", "Deine Fächer. Dein Tempo.\nUnd jeden Tag ein kleines Erfolgserlebnis.")
            if !SupabaseConfig.configured { Text("E-Mail und Google werden verfügbar, sobald Supabase verbunden ist.").font(StudyStyle.font(12, bold: false)).foregroundStyle(StudyStyle.muted) }
            if let notice = account.notice { Text(notice).font(.footnote).foregroundStyle(StudyStyle.muted) }
        case 1:
            title("Dein Start\nmit StudyGo.", "Wir schicken dir einen Anmeldecode. Ein Passwort brauchst du nicht.")
            FinoView().frame(height: 175).frame(maxWidth: .infinity)
            TextField("Deine E-Mail-Adresse", text: $email).textContentType(.emailAddress).focused($focused).onSubmit { if validEmail { advance() } }.modifier(StudyInput())
            #if os(iOS)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            #endif
        case 2:
            title("Post für dich!", "Gib den Code ein, den wir an \(email) geschickt haben.")
            FinoView().frame(height: 175).frame(maxWidth: .infinity)
            TextField("Anmeldecode", text: $code).textContentType(.oneTimeCode).focused($focused).modifier(StudyInput())
            #if os(iOS)
                .keyboardType(.numberPad)
            #endif
                .onChange(of: code) { _, value in code = String(value.filter { ("0"..."9").contains($0) }.prefix(10)) }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = max(0, Int(ceil(resendAt.timeIntervalSince(context.date))))
                Button(wait > 0 ? "Neuer Code in \(wait) s" : "Code erneut senden") { sendCode() }.disabled(wait > 0 || account.busy)
            }
            Button("E-Mail-Adresse ändern") { move(1); code = "" }.font(.footnote)
        case 3:
            FinoView().frame(height: 155).frame(maxWidth: .infinity)
            title("Wie heisst du?", "Ich bin Fino. Schön, dass du da bist!")
            Text("DEIN VORNAME").font(StudyStyle.font(12)).foregroundStyle(Color.accentColor)
            TextField("Dein Vorname", text: $draft.name).textContentType(.givenName).focused($focused).modifier(StudyInput())
                .onChange(of: draft.name) { _, value in draft.name = String(value.prefix(50)) }
                .onSubmit { if allowed { advance() } }
            Text("So sprechen wir dich in StudyGo an.").font(StudyStyle.font(14, bold: false)).foregroundStyle(StudyStyle.muted)
        case 4:
            title("Lernen, das in\ndein Leben passt.", "Wie oft und wie lange möchtest du lernen?")
            GoalControls(days: $draft.days, minutes: $draft.minutes)
            Text("Tippe auf eine Zahl oder ziehe den Regler.").font(StudyStyle.font(12, bold: false)).foregroundStyle(StudyStyle.muted)
        case 5:
            title("Was möchtest\ndu lernen?", "Wähle deine Fächer. Du kannst sie später jederzeit ändern.")
            SubjectPicker(selection: $draft.subjects)
            Text("Mehrere Fächer sind möglich.").font(StudyStyle.font(13, bold: false)).foregroundStyle(StudyStyle.muted)
        default:
            Text("DEIN ERSTER SCHRITT IST GESCHAFFT").font(StudyStyle.font(11)).foregroundStyle(Color.accentColor)
            FinoView().frame(height: 240).frame(maxWidth: .infinity)
            title("Bereit, \(trimmedName)?", "Dein Lernabenteuer kann beginnen.")
            VStack(alignment: .leading, spacing: 12) {
                Label("\(draft.days) Tage × \(draft.minutes) Min. = \(draft.days * draft.minutes) Min. pro Woche", systemImage: "sparkles")
                Text(Subject.all.filter { draft.subjects.contains($0.id) }.map(\.id).joined(separator: " · "))
            }.font(StudyStyle.font(15)).padding(20).frame(maxWidth: .infinity, alignment: .leading).background(StudyStyle.mint, in: RoundedRectangle(cornerRadius: 20))
        }
    }
    private func title(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(StudyStyle.font(31)).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(StudyStyle.font(16, bold: false)).foregroundStyle(StudyStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var buttonTitle: String {
        switch step { case 1: "Code anfordern"; case 2: "Code bestätigen"; case 4: "Passt zu mir"; case 5: "Mein Lernstart"; case 6: "Zu meinem Lernstart"; default: "Weiter" }
    }
    private func move(_ next: Int) { focused = false; withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { step = next } }
    private func resume() { draft = account.profile; move(account.identity == nil ? 0 : 3) }
    private func sendCode() {
        email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        account.perform { try await account.requestCode(email: email); resendAt = .now.addingTimeInterval(60); code = ""; move(2) }
    }
    private func advance() {
        guard allowed else { return }
        focused = false
        switch step {
        case 1: sendCode()
        case 2: account.perform { try await account.verify(email: email, code: code) }
        case 3: draft.name = trimmedName; account.saveProfile(draft); move(4)
        case 4, 5: account.saveProfile(draft); move(step + 1)
        case 6: draft.completed = true; account.saveProfile(draft)
        default: break
        }
    }
}

struct StudyInput: ViewModifier {
    func body(content: Content) -> some View {
        content.font(StudyStyle.font(18, bold: false)).textFieldStyle(.plain).padding(20)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.accentColor, lineWidth: 2))
    }
}
