import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AccountStore.self) private var account
    @Environment(StudyContentStore.self) private var content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabPositions
    @State private var tab: Section = .home
    @State private var visitedTabs: Set<Section> = [.home]
    @AppStorage("firstName") private var name = ""
    @AppStorage("weeklyGoal") private var goal = 5
    @Query(sort: \StudyDeck.created, order: .reverse) private var decks: [StudyDeck]
    @Query private var history: [StudyDay]
    @State private var creating = false
    @State private var session: StudyDeck?
    @State private var testing = false
    @State private var statistics = false

    private var latest: StudyDeck? {
        decks.max { ($0.lastStudied ?? .distantPast) < ($1.lastStudied ?? .distantPast) }
    }

    private func learnedDays(_ now: Date) -> Set<Date> {
        Set(StudyWeek.days(at: now)).intersection(history.map(\.date))
    }

    private let ink = Color(red: 14 / 255, green: 47 / 255, blue: 39 / 255)
    private let green = Color("AccentColor")
    private let muted = Color(red: 73 / 255, green: 98 / 255, blue: 90 / 255)
    private let canvas = Color(red: 247 / 255, green: 250 / 255, blue: 248 / 255)
    private let mint = Color(red: 218 / 255, green: 245 / 255, blue: 235 / 255)
    private let lime = Color(red: 233 / 255, green: 246 / 255, blue: 210 / 255)
    private let brandGradient = LinearGradient(
        colors: [
            Color(red: 157 / 255, green: 231 / 255, blue: 94 / 255),
            Color(red: 63 / 255, green: 212 / 255, blue: 190 / 255)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    private enum Section: String, CaseIterable {
        case home = "Home"
        case decks = "Decks"
        case scan = "Scan"
        case tests = "Tests"
        case profile = "Profil"

        var icon: String {
            self == .profile ? "ProfileIcon" : rawValue + "Icon"
        }
    }

    var body: some View {
        ZStack {
            if !name.isEmpty {
                ForEach(Section.allCases.filter { $0 == tab || visitedTabs.contains($0) }, id: \.self) { section in
                    page(section)
                        .opacity(tab == section ? 1 : 0)
                        .allowsHitTesting(tab == section)
                        .accessibilityHidden(tab != section)
                        .disabled(tab != section)
                }
            }
        }
        .onChange(of: tab) { _, selected in visitedTabs.insert(selected) }
        .safeAreaInset(edge: .top) {
            if let message = content.message {
                VStack(spacing: 6) {
                    Text(message).font(.footnote)
                    Button("Erneut laden") { Task { await content.reload() } }.disabled(content.busy)
                }.padding(12).frame(maxWidth: .infinity).background(.yellow.opacity(0.15))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !name.isEmpty { tabBar
                .padding(.bottom, 8)
                .background(canvas) }
        }
        .background(canvas.ignoresSafeArea())
        .foregroundStyle(ink)
        .tint(green)
        .preferredColorScheme(.light)
        .sheet(isPresented: $creating) { DeckEditor { creating = false } }
        .sheet(item: $session) { deck in StudySession(deck: deck, testing: testing) }
        .sheet(isPresented: $statistics) {
            TimelineView(.everyMinute) { timeline in
                let learned = learnedDays(timeline.date)
                VStack(spacing: 16) {
                    heading("Diese Woche")
                    ForEach(StudyWeek.days(at: timeline.date), id: \.self) { day in
                        HStack {
                            Text(day.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: "de_CH"))))
                            Spacer()
                            Image(systemName: learned.contains(day) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(green)
                                .accessibilityLabel(learned.contains(day) ? "Gelernt" : "Offen")
                        }
                    }
                    Button("Fertig") { statistics = false }
                }.padding(24).frame(minWidth: 300)
            }
        }
    }

    @ViewBuilder
    private func page(_ section: Section) -> some View {
        switch section {
        case .home: home
        case .decks, .tests:
            DecksView(creating: $creating, testing: section == .tests) { deck in
                testing = section == .tests
                session = deck
            }
        case .scan: ScanView()
        case .profile: ProfileView(onboarding: false)
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(.studygoLogo)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Studygo")
                        .font(.custom("Inter-Bold", size: 23, relativeTo: .title2))
                        .tracking(-0.8)
                    Spacer()
                    Button {
                        selectTab(.profile)
                    } label: {
                        Text(name.prefix(1).uppercased())
                            .font(.custom("Inter-Bold", size: 15, relativeTo: .subheadline))
                            .foregroundStyle(green)
                            .frame(width: 44, height: 44)
                            .background(mint, in: Circle())
                    }
                    .accessibilityLabel("Profil öffnen")
                }
                .padding(.bottom, 26)

                Text("DEIN LERNPLAN")
                    .font(.custom("Inter-Bold", size: 11, relativeTo: .caption2))
                    .tracking(1.3)
                    .foregroundStyle(green)
                    .padding(.bottom, 6)
                Text("Hoi \(name)!")
                    .font(.custom("Inter-Bold", size: 35, relativeTo: .largeTitle))
                    .tracking(-1.1)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 19)

                VStack(alignment: .leading, spacing: 8) {
                    Label("\(account.profile.days) Tage × \(account.profile.minutes) Min. pro Woche", systemImage: "calendar")
                        .font(.custom("Inter-Bold", size: 14))
                    Text(Subject.all.filter { account.profile.subjects.contains($0.id) }.map(\.id).joined(separator: " · "))
                        .font(.custom("Inter-Regular", size: 13))
                        .foregroundStyle(muted)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(mint, in: RoundedRectangle(cornerRadius: 18))
                .padding(.bottom, 20)

                continueCard
                    .padding(.bottom, 26)

                heading("Schnellstart")
                    .padding(.bottom, 13)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { quickActions }
                    VStack(spacing: 12) { quickActions }
                }
                .padding(.bottom, 26)

                heading("Diese Woche")
                    .padding(.bottom, 13)
                TimelineView(.everyMinute) { time in weeklyProgress(learnedDays(time.date).count) }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.top)
        .buttonStyle(.plain)
    }

    private var continueCard: some View {
        let deck = latest
        return VStack(alignment: .leading, spacing: 0) {
            Text(deck?.lastStudied == nil ? "LOSLEGEN" : "WEITERLERNEN")
                .font(.custom("Inter-Bold", size: 11, relativeTo: .caption2))
                .tracking(1.2)
                .padding(.bottom, 9)
            Text(deck?.title ?? "Erstelle dein erstes Deck")
                .font(.custom("Inter-Bold", size: 31, relativeTo: .title))
                .tracking(-0.9)
                .padding(.bottom, 4)
            Text(deck.map { "Karte \($0.position + 1) von \($0.cards.count)" } ?? "Sammle deine Vokabeln an einem Ort.")
                .font(.custom("Inter-Regular", size: 15, relativeTo: .subheadline))
                .padding(.bottom, 17)
            Button {
                if let deck { testing = false; session = deck } else { creating = true }
            } label: {
                HStack(spacing: 10) {
                    Text(deck == nil ? "Deck erstellen" : deck?.lastStudied == nil ? "Lernen starten" : "Fortsetzen")
                        .font(.custom("Inter-Bold", size: 14, relativeTo: .subheadline))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 17)
                .frame(minHeight: 44)
                .background(ink, in: Capsule())
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 24)
                .fill(brandGradient)
                .shadow(color: ink.opacity(0.07), radius: 9, y: 4)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.custom("Inter-Bold", size: 20, relativeTo: .title3))
            .tracking(-0.5)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var quickActions: some View {
        quickAction("Scan", subtitle: "Lernziele oder Voci", icon: "QuickScanIcon", color: mint, destination: .scan)
        quickAction("Probeprüfung", subtitle: "Wissen testen", icon: "TestsIcon", color: lime, destination: .tests)
    }

    private func quickAction(_ title: String, subtitle: String, icon: String, color: Color, destination: Section) -> some View {
        Button {
            selectTab(destination)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Image(icon)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                    .foregroundStyle(green)
                    .accessibilityHidden(true)
                    .padding(.bottom, 10)
                Text(title)
                    .font(.custom("Inter-Bold", size: 16, relativeTo: .headline))
                    .tracking(-0.35)
                Text(subtitle)
                    .font(.custom("Inter-Regular", size: 13, relativeTo: .footnote))
                    .foregroundStyle(muted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func weeklyProgress(_ count: Int) -> some View {
        Button {
            statistics = true
        } label: {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 15) {
                    Text(goal == 1 ? "\(count) von 1 Lerntag" : "\(count) von \(goal) Lerntagen")
                        .font(.custom("Inter-Bold", size: 16, relativeTo: .headline))
                    GeometryReader { geometry in
                        Capsule().fill(mint)
                            .overlay(alignment: .leading) {
                                Capsule().fill(brandGradient)
                                    .frame(width: geometry.size.width * min(1, CGFloat(count) / CGFloat(max(goal, 1))))
                            }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(green)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 17)
            .padding(.trailing, 21)
            .frame(minHeight: 86)
            .background {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.white)
                    .shadow(color: ink.opacity(0.05), radius: 8, y: 3)
            }
        }
        .accessibilityHint("Öffnet die Lernstatistik")
    }

    private func selectTab(_ section: Section) {
        guard section != tab else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            tab = section
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Section.allCases, id: \.self) { section in
                Button {
                    selectTab(section)
                } label: {
                    VStack(spacing: 4) {
                        Image(section.icon)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                        Text(section.rawValue)
                            .font(.custom("Inter-Bold", size: 11, relativeTo: .caption2))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(tab == section ? .white : muted)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Capsule())
                }
                .matchedGeometryEffect(id: section, in: tabPositions)
                .accessibilityAddTraits(tab == section ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .background {
            Capsule()
                .fill(green)
                .matchedGeometryEffect(id: tab, in: tabPositions, isSource: false)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 6)
        .frame(height: 66)
        .background {
            RoundedRectangle(cornerRadius: 28)
                .fill(.white)
                .shadow(color: ink.opacity(0.08), radius: 10, y: 3)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: 456)
    }

}

#Preview {
    ContentView().environment(StudyContentStore()).environment(AccountStore(restoreSession: false)).modelContainer(for: [StudyDeck.self, StudyDay.self], inMemory: true)
}
