import AVFoundation
import SwiftUI
import Speech

struct PronunciationPractice: View {
    let voice: StudyVoice
    let language: String
    let onTranscript: (String) -> Void
    @State private var recognition: SFSpeechRecognitionTask?
    @State private var recognitionID = UUID()
    @State private var recorder: AVAudioRecorder?
    @State private var player: AVAudioPlayer?
    @State private var recordingURL: URL?
    @State private var permissionTask: Task<Void, Never>?
    @State private var message = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: recorder == nil ? "waveform" : "waveform.circle.fill")
                    .font(.title2).frame(width: 44, height: 44)
                    .background(PracticeMode.speak.details.color, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Deine Aussprache").font(.headline)
                    if let recorder {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let seconds = Int(recorder.currentTime)
                            Text(String(format: "Aufnahme läuft · %d:%02d", seconds / 60, seconds % 60))
                                .font(.subheadline.monospacedDigit())
                        }
                    } else {
                        Text(recordingURL == nil ? "Bereit zur Aufnahme" : "Zum Anhören bereit").font(.subheadline)
                    }
                }
            }
            Button {
                if let recorder {
                    recorder.stop()
                    self.recorder = nil
                    releaseAudioSession()
                    voice.recording = false
                } else {
                    permissionTask = Task { await start() }
                }
            } label: {
                Label(recorder != nil ? "Aufnahme beenden" : recordingURL == nil ? "Aufnehmen" : "Erneut aufnehmen",
                      systemImage: recorder != nil ? "stop.circle.fill" : "mic.fill")
            }.buttonStyle(PracticeActionStyle()).disabled(permissionTask != nil || recognition != nil)
            if let recordingURL, recorder == nil {
                Button(recognition == nil ? "Aufnahme prüfen" : "Wort wird erkannt …", systemImage: "waveform.badge.magnifyingglass") {
                    recognize(recordingURL)
                }.disabled(recognition != nil)
                Button("Aufnahme anhören", systemImage: "play.fill") {
                    do {
                        player?.stop()
                        let audio = try AVAudioPlayer(contentsOf: recordingURL)
                        guard audio.play() else { throw CocoaError(.fileReadUnknown) }
                        player = audio
                        message = ""
                    } catch { message = "Die Aufnahme lässt sich gerade nicht abspielen." }
                }.buttonStyle(.bordered)
            }
            if !message.isEmpty { Text(message).font(.footnote) }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(studyInk.opacity(0.09)))
            .onDisappear { cleanUp() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { cleanUp() }
            }
    }

    private func recognize(_ url: URL) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            message = "Für diese Sprache ist die Spracherkennung auf dem Gerät gerade nicht verfügbar."
            return
        }
        player?.stop()
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let id = UUID()
        recognitionID = id
        message = ""
        recognition = recognizer.recognitionTask(with: request, resultHandler: Self.handler { transcript in
            guard id == recognitionID else { return }
            recognitionID = UUID()
            recognition = nil
            if let transcript, !transcript.studyAnswer.isEmpty { onTranscript(transcript) }
            else { message = "Kein Wort sicher erkannt. Nimm es nochmals auf." }
        })
    }

    private nonisolated static func handler(_ finish: @escaping @MainActor @Sendable (String?) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            guard result?.isFinal == true || error != nil else { return }
            let words = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            Task { @MainActor in finish(words) }
        }
    }

    private func start() async {
        defer { permissionTask = nil }
        voice.stop()
        let permitted = await AVCaptureDevice.requestAccess(for: .audio)
        guard !Task.isCancelled else { return }
        guard permitted else {
            message = "Für Aufnahmen kannst du das Mikrofon in den Systemeinstellungen freigeben."
            return
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard !Task.isCancelled else { return }
        guard status == .authorized else {
            message = "Erlaube die Spracherkennung in den Systemeinstellungen, um deine Aufnahme prüfen zu lassen."
            return
        }
        voice.stop()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        do {
            player?.stop()
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let audio = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1
            ])
            guard audio.record() else { throw CocoaError(.fileWriteUnknown) }
            if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
            recordingURL = url
            recorder = audio
            voice.recording = true
            message = ""
        } catch {
            releaseAudioSession()
            try? FileManager.default.removeItem(at: url)
            message = "Die Aufnahme konnte nicht starten. Prüfe dein Mikrofon."
        }
    }

    private func releaseAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func cleanUp() {
        recognitionID = UUID()
        recognition?.cancel()
        recognition = nil
        voice.recording = false
        permissionTask?.cancel()
        player?.stop()
        recorder?.stop()
        if recorder != nil || player != nil { releaseAudioSession() }
        recorder = nil
        player = nil
        if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
        recordingURL = nil
    }
}
