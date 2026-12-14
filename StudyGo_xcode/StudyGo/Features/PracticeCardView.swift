import SwiftUI

struct SessionHeader: View {
    @Environment(\.dismiss) private var dismiss
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.stack.fill")
                .frame(width: 32, height: 32).background(.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.callout.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(studyInk.opacity(0.055)).padding(5))
            }.buttonStyle(.plain).accessibilityLabel("Schliessen")
        }
    }
}

struct PracticeProgress: View {
    let mode: String
    let index: Int
    let count: Int

    var body: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title; Spacer(minLength: 12); counter }
                VStack(alignment: .leading, spacing: 6) { title; counter }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(studyInk.opacity(0.09))
                    Capsule().fill(Color(red: 0.14, green: 0.50, blue: 0.36))
                        .frame(width: geometry.size.width * CGFloat(index + 1) / CGFloat(max(1, count)))
                }
            }.frame(height: 5).accessibilityHidden(true)
        }
    }

    private var title: some View { Text(mode).font(.custom("Inter-Bold", size: 27, relativeTo: .title2)) }
    private var counter: some View { Text("Wort \(index + 1) von \(count)").font(.caption.weight(.medium).monospacedDigit()) }
}

struct PracticeWordCard: View {
    let card: VocabularyCard
    let mode: PracticeMode
    let revealed: Bool
    let answered: Bool

    var body: some View {
        VStack(alignment: mode == .cards ? .center : .leading, spacing: 16) {
            if let source = card.source {
                let reference = source.detail.isEmpty ? source.name : source.detail
                if !reference.isEmpty {
                    Label(reference, systemImage: "bookmark").font(.caption.weight(.medium))
                }
            }
            if !answered {
                switch mode {
                case .cards:
                    Label(revealed ? "Rückseite" : "Vorderseite", systemImage: "rectangle.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                case .speak:
                    Label("Sprich das Wort laut aus.", systemImage: "waveform").font(.subheadline)
                case .choose:
                    Text("Welche Übersetzung passt?").font(.subheadline)
                case .write:
                    Text("Wie lautet die Übersetzung?").font(.subheadline)
                }
            }
            Text(revealed && mode == .cards ? card.answer : card.question)
                .font(.custom("Inter-Bold", size: 33, relativeTo: .largeTitle))
                .tracking(-0.8).fixedSize(horizontal: false, vertical: true)
            if revealed { Text(mode == .cards ? card.question : card.answer).font(.title3.weight(.medium)) }
            if (answered || revealed), let example = card.example, !example.isEmpty {
                Divider()
                Text(example).font(.system(.body, design: .serif).italic()).foregroundStyle(studyInk.opacity(0.8))
            }
        }
        .multilineTextAlignment(mode == .cards ? .center : .leading)
        .padding(22).frame(maxWidth: .infinity, minHeight: mode == .cards ? 265 : nil,
                           alignment: mode == .cards ? .center : .leading)
        .background(LinearGradient(colors: [mode.details.color, Color(red: 0.92, green: 0.97, blue: 0.93)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
        .background {
            if mode == .cards {
                RoundedRectangle(cornerRadius: 22).fill(.white)
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(studyInk.opacity(0.14)))
                    .padding(.horizontal, 7).offset(y: 6)
            }
        }
    }
}

struct PracticeCorrection: View {
    let verdict: AnswerVerdict
    let response: String
    let solution: String
    var spoken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(verdict.correct ? "Richtig · +1 Punkt" : "Noch nicht richtig",
                  systemImage: verdict.correct ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.headline).padding(.horizontal, 18).padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(verdict.correct ? studyInk : Color(red: 0.45, green: 0.21, blue: 0.08))
                .background(verdict.correct ? Color(red: 0.86, green: 0.95, blue: 0.87) : Color(red: 1, green: 0.92, blue: 0.84))
            VStack(alignment: .leading, spacing: 14) {
                if spoken || response.studyAnswer != solution.studyAnswer {
                    answerRow(spoken ? "Erkannt" : "Deine Antwort", value: response, primary: false)
                }
                answerRow(spoken ? "Zielwort" : "Musterlösung", value: solution, primary: true)
                if let reason = verdict.explanation {
                    Divider()
                    Label("KI-Erklärung", systemImage: "sparkles").font(.subheadline.bold())
                    Text(reason).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(18)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .background(.white).clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(studyInk.opacity(0.09)))
    }

    private func answerRow(_ title: String, value: String, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(primary ? .title3.bold() : .body).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

struct PracticeFooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Image(systemName: symbol).font(.headline)
            }.foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: .infinity).background(studyInk, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain).padding(.horizontal, 22).padding(.vertical, 10)
            .frame(maxWidth: 500).frame(maxWidth: .infinity).background(.regularMaterial)
    }
}

struct PracticeActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(studyInk, in: RoundedRectangle(cornerRadius: 15))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
    }
}

struct ChoiceAnswerRow: View {
    let number: Int
    let answer: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(verbatim: ["A", "B", "C", "D"][number])
                    .font(.subheadline.bold())
                    .frame(width: 34, height: 34)
                    .background(PracticeMode.choose.details.color, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text(answer).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "circle").foregroundStyle(studyInk.opacity(0.45)).accessibilityHidden(true)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(studyInk.opacity(0.13)))
        }.buttonStyle(.plain)
    }
}
