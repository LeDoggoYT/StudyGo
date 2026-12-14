import AVFoundation
import PhotosUI
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ScanView: View {
    @Environment(AccountStore.self) private var account

    private struct PhotoInput: Identifiable {
        enum Source { case library(PhotosPickerItem), camera(Data), file(URL) }
        let source: Source
        let id = UUID()
    }

    private struct Analysis: Identifiable {
        let mode: ScanStudyMode
        let id = UUID()
    }

    @State private var photoSelection: PhotosPickerItem?
    @State private var input: PhotoInput?
    @State private var jpeg: Data?
    @State private var recognizedText: [ScanStudyMode: String] = [:]
    @State private var analysis: Analysis?
    @State private var results: [ScanStudyMode: ScanStudyResult] = [:]
    @State private var displayedMode: ScanStudyMode?
    @State private var message: String?
    @State private var authorizingCamera = false
    @State private var savedDeckTitle: String?
    @State private var showingCamera = false
    #if os(macOS)
    @State private var showingFilePicker = false
    #endif

    private let mint = Color(red: 218 / 255, green: 245 / 255, blue: 235 / 255)

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Scan")
                        .font(.custom("Inter-Bold", size: 30, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Lernziele oder Voci scannen")
                            .font(.custom("Inter-Bold", size: 22, relativeTo: .title2))
                            .accessibilityAddTraits(.isHeader)
                        Text("Fotografiere eine Seite bei gutem Licht oder wähle ein vorhandenes Foto.")
                            .font(.subheadline)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { sources }
                            VStack(alignment: .leading, spacing: 10) { sources }
                        }
                        .disabled(input != nil || analysis != nil || authorizingCamera)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(mint, in: RoundedRectangle(cornerRadius: 22))

                    if input != nil { ProgressView("Foto wird geladen …") }
                    if let jpeg, let image = preview(jpeg) {
                        image.resizable().scaledToFit()
                            .frame(maxHeight: 260)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel("Ausgewähltes Lernblatt")
                        recognitionControls.id("scan-choice")
                    }
                    if let message {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                    }
                    if let mode = displayedMode, let result = Binding($results[mode]) {
                        ScanResultPreview(result: result, savedTitle: $savedDeckTitle).id(mode)
                    }
                }
                .padding(22)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: displayedMode) { _, mode in
                if mode != nil { scroll.scrollTo("scan-choice", anchor: .top) }
            }
        }
        #if os(macOS)
        .sheet(isPresented: $showingCamera) {
            ScanCamera { load(.camera($0)) }
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.image]) { selection in
            switch selection {
            case .success(let url): load(.file(url))
            case .failure: message = "Die Datei konnte nicht geöffnet werden."
            }
        }
        #else
        .fullScreenCover(isPresented: $showingCamera) {
            ScanCamera { data in
                showingCamera = false
                if let data { load(.camera(data)) }
            } onFailure: {
                showingCamera = false
                message = "Das Foto konnte nicht aufgenommen werden. Versuche es erneut."
            }
            .ignoresSafeArea()
        }
        #endif
        .onChange(of: photoSelection) { _, selection in
            guard let selection else { return }
            load(.library(selection))
            photoSelection = nil
        }
        .task(id: input?.id) {
            if let input { await prepare(input) }
        }
        .task(id: analysis?.id) {
            if let jpeg, let analysis { await recognize(jpeg, request: analysis) }
        }
    }

    @ViewBuilder
    private var sources: some View {
        Button("Fotografieren", systemImage: "camera.fill", action: openCamera)
            .buttonStyle(.borderedProminent)
        PhotosPicker(selection: $photoSelection, matching: .images) {
            Label("Fotos", systemImage: "photo.on.rectangle")
        }
        .buttonStyle(.bordered)
        #if os(macOS)
        Button("Datei öffnen", systemImage: "folder") { showingFilePicker = true }
            .buttonStyle(.bordered)
        #endif
    }

    @ViewBuilder
    private var recognitionControls: some View {
        if let analysis {
            HStack {
                ProgressView(analysis.mode == .learningGoals ? "Lernziele werden zusammengefasst …" : "Voci werden zugeordnet …")
                Spacer()
                Button("Abbrechen") { self.analysis = nil }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Inhalt auswählen").font(.headline).accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { contentChoices }
                    VStack(alignment: .leading, spacing: 10) { contentChoices }
                }
                if account.session != nil, recognizedText[.learningGoals] == nil {
                    Text("Wenn die Online-Erkennung verfügbar ist, verarbeitet OCR.space dein Foto.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var contentChoices: some View {
        Button("Lernziele", systemImage: "target") { start(.learningGoals) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityHint("Fasst die Lernziele auf dem Foto zusammen")
        Button("Voci", systemImage: "text.bubble") { start(.vocabulary) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityHint("Ordnet die Voci nach Sprachpaar")
    }

    private func start(_ mode: ScanStudyMode) {
        message = nil
        if results[mode] != nil {
            displayedMode = mode
            return
        }
        displayedMode = nil
        analysis = Analysis(mode: mode)
    }

    private func openCamera() {
        #if os(iOS)
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            message = "Auf diesem Gerät ist keine Kamera verfügbar. Wähle ein Foto aus deiner Mediathek."
            return
        }
        #endif
        authorizingCamera = true
        message = nil
        Task {
            defer { authorizingCamera = false }
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: granted = true
            case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
            default: granted = false
            }
            if granted {
                showingCamera = true
            } else {
                message = "Erlaube den Kamerazugriff in den Systemeinstellungen oder wähle ein vorhandenes Foto."
            }
        }
    }

    private func load(_ source: PhotoInput.Source) {
        analysis = nil
        jpeg = nil
        recognizedText.removeAll()
        results.removeAll()
        savedDeckTitle = nil
        displayedMode = nil
        message = nil
        input = PhotoInput(source: source)
    }

    private func prepare(_ incoming: PhotoInput) async {
        defer { if input?.id == incoming.id { input = nil } }
        do {
            let data: Data
            switch incoming.source {
            case .camera(let captured): data = captured
            case .library(let item):
                guard let selected = try await item.loadTransferable(type: Data.self) else { throw ScanImage.unreadableImage }
                data = selected
            case .file(let url):
                data = try await Task.detached { try ScanImage.readFile(url) }.value
            }
            try Task.checkCancellation()
            let prepared = try await Task.detached(priority: .userInitiated) { try ScanImage.prepare(data) }.value
            guard !Task.isCancelled, input?.id == incoming.id else { return }
            jpeg = prepared
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, input?.id == incoming.id else { return }
            message = (error as? ScanFailure)?.message ?? ScanImage.unreadableImage.message
        }
    }

    private func recognize(_ jpeg: Data, request: Analysis) async {
        defer { if analysis?.id == request.id { analysis = nil } }
        do {
            let text: String
            if let cached = recognizedText[request.mode] {
                text = cached
            } else {
                if request.mode == .learningGoals, account.session != nil { try? await account.refreshIfNeeded() }
                try Task.checkCancellation()
                guard analysis?.id == request.id else { return }
                let vocabulary = request.mode == .vocabulary
                text = try await ScanRecognition().recognize(jpeg: jpeg, accessToken: vocabulary ? nil : account.session?.access_token,
                                                             vocabularyLayout: vocabulary)
                guard !Task.isCancelled, analysis?.id == request.id else { return }
                recognizedText[request.mode] = text
            }
            let interpreted = try await ScanStudyAnalysis.analyze(text, as: request.mode)
            guard !Task.isCancelled, analysis?.id == request.id else { return }
            results[request.mode] = interpreted
            displayedMode = request.mode
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, analysis?.id == request.id else { return }
            message = (error as? ScanFailure)?.message ?? "Das Foto konnte nicht gelesen werden. Versuche es erneut."
        }
    }

    private func preview(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        UIImage(data: data).map { Image(uiImage: $0) }
        #endif
    }
}

private struct ScanResultPreview: View {
    @Binding var result: ScanStudyResult
    @State private var editing = false
    @State private var choosingDeck = false
    @Binding var savedTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch result.content {
            case .learningGoals(let points):
                title("Lernziele", icon: "target")
                if points.isEmpty {
                    Text("Auf dem Foto sind keine Lernziele erkennbar.").font(.subheadline)
                }
                ForEach(points, id: \.self) { point in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("•").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                        Text(verbatim: point).fixedSize(horizontal: false, vertical: true)
                    }
                }
                rawTextDisclosure
            case .vocabulary(let pairs, let unassigned):
                HStack {
                    title("Voci", icon: "text.bubble")
                    Spacer()
                    if !pairs.isEmpty && savedTitle == nil {
                        Button(editing ? "Fertig" : "Bearbeiten") { editing.toggle() }
                            .buttonStyle(.bordered)
                    }
                }
                vocabularyGroup(.french)
                vocabularyGroup(.english)
                if !pairs.isEmpty {
                    if let savedTitle {
                        Label("In „\(savedTitle)“ gespeichert", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                    } else {
                        let incomplete = pairs.contains { $0.expression.scanTrimmed.isEmpty || $0.german.scanTrimmed.isEmpty }
                        Button("In Deck speichern", systemImage: "rectangle.stack.badge.plus") {
                            editing = false
                            choosingDeck = true
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(incomplete)
                        if incomplete {
                            Text("Ergänze vor dem Speichern die fehlenden Wörter oder Übersetzungen.")
                                .font(.subheadline)
                        }
                    }
                }
                if !unassigned.isEmpty {
                    Text("Ohne eindeutige Zuordnung").font(.subheadline.weight(.semibold))
                    ForEach(unassigned, id: \.self) { line in Text(verbatim: line).font(.subheadline) }
                }
                if pairs.isEmpty, unassigned.isEmpty {
                    Text("Auf dem Blatt wurden keine lesbaren Voci gefunden.").font(.subheadline)
                }
                rawTextDisclosure
            }
        }
        #if os(iOS)
        .toolbar {
            if editing {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { editing = false }
                }
            }
        }
        #endif
        .sheet(isPresented: $choosingDeck) {
            ScanDeckSheet(pairs: result.vocabularyPairs) { title in
                savedTitle = title
                choosingDeck = false
            }
        }
        .textSelection(.enabled)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func title(_ text: LocalizedStringKey, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.custom("Inter-Bold", size: 20, relativeTo: .title3))
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func vocabularyGroup(_ language: ScanLanguage) -> some View {
        let indices = result.vocabularyPairs.indices.filter { result.vocabularyPairs[$0].language == language }
        if !indices.isEmpty {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    tableCell(language.label)
                    tableCell("Deutsch")
                    tableCell("Sätze")
                }
                .accessibilityAddTraits(.isHeader)
                .font(.subheadline.weight(.semibold))
                .background(Color.accentColor.opacity(0.13))
                ForEach(indices, id: \.self) { index in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    vocabularyRow($result.vocabularyPairs[index], number: index + 1)
                }
            }
            .font(.subheadline)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary)
                    .allowsHitTesting(false)
            }
        }
    }

    private func vocabularyRow(_ pair: Binding<ScanVocabularyPair>, number: Int) -> some View {
        let example = Binding<String>(
            get: { pair.wrappedValue.example ?? "" },
            set: { pair.wrappedValue.example = $0.isEmpty ? nil : $0 }
        )
        return GridRow {
            vocabularyCell(pair.expression, label: pair.wrappedValue.language.label, number: number)
            VStack(alignment: .leading, spacing: 0) {
                vocabularyCell(pair.german, label: "Deutsch", number: number)
                if pair.wrappedValue.estimated {
                    Text("Geschätzt").font(.caption2).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.bottom, 6)
                }
            }
            vocabularyCell(example, label: "Satz", number: number, optional: true)
        }
    }

    @ViewBuilder
    private func vocabularyCell(_ value: Binding<String>, label: String, number: Int, optional: Bool = false) -> some View {
        if editing {
            TextField(label, text: value, axis: .vertical)
                .textFieldStyle(.plain)
                .accessibilityLabel("\(label), Eintrag \(number)")
                .padding(4)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                .padding(2)
        } else {
            tableCell(value.wrappedValue.isEmpty && !optional ? "Nicht lesbar" : value.wrappedValue)
        }
    }

    private func tableCell(_ text: String) -> some View {
        Text(verbatim: text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
    }

    private var rawTextDisclosure: some View {
        DisclosureGroup("Erkannter Text") { rawText.padding(.top, 6) }
            .font(.subheadline)
    }

    private var rawText: some View {
        Text(verbatim: result.text.replacingOccurrences(of: "\t", with: "  |  "))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
