import SwiftUI

#if os(macOS)
import AppKit
import AVFoundation

// Capture session operations are serialized off the main thread.
nonisolated private final class MacCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private struct Capture {
        let id: Int64
        let completion: @Sendable (Data?) -> Void
        var data: Data?
    }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "studygo.scan.camera")
    private let output = AVCapturePhotoOutput()
    private var pending: Capture?

    func start(completion: @escaping @Sendable (String?) -> Void) {
        queue.async {
            do {
                if self.session.inputs.isEmpty { try self.configure() }
                self.session.startRunning()
                completion(self.session.isRunning ? nil : "Die Kamera konnte nicht gestartet werden.")
            } catch {
                completion(error.localizedDescription)
            }
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(for: .video) else {
            throw ScanFailure(message: "Keine Kamera gefunden. Wähle ein vorhandenes Foto aus.")
        }
        let input: AVCaptureDeviceInput
        do { input = try AVCaptureDeviceInput(device: device) }
        catch { throw ScanFailure(message: "Die Kamera konnte nicht geöffnet werden.") }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else {
            throw ScanFailure(message: "Die Kamera ist gerade nicht verfügbar.")
        }
        session.addInput(input)
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw ScanFailure(message: "Die Kamera ist gerade nicht verfügbar.")
        }
        session.addOutput(output)
    }

    func stop() {
        queue.async {
            self.pending = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func capture(completion: @escaping @Sendable (Data?) -> Void) {
        queue.async {
            guard self.session.isRunning, self.pending == nil,
                  self.output.connection(with: .video)?.isActive == true else {
                completion(nil)
                return
            }
            let settings = AVCapturePhotoSettings()
            self.pending = Capture(id: settings.uniqueID, completion: completion)
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            if self.pending?.id == id { self.pending?.data = data }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = settings.uniqueID
        let succeeded = error == nil
        queue.async {
            guard let capture = self.pending, capture.id == id else { return }
            self.pending = nil
            capture.completion(succeeded ? capture.data : nil)
        }
    }
}

struct ScanCamera: View {
    @Environment(\.dismiss) private var dismiss
    @State private var camera = MacCamera()
    @State private var active = false
    @State private var ready = false
    @State private var capturing = false
    @State private var message: String?
    let receive: (Data) -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Blatt fotografieren").font(.headline)
                Spacer()
                Button("Schliessen") { dismiss() }
            }
            ZStack {
                CameraPreview(session: camera.session)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                if !ready, message == nil {
                    ProgressView("Kamera wird geöffnet …")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(minHeight: 250)
            if let message { Text(message).font(.callout) }
            Button("Foto aufnehmen", systemImage: "camera.fill", action: capture)
                .buttonStyle(.borderedProminent)
                .disabled(!ready || capturing)
        }
        .padding(20)
        .frame(minWidth: 380, idealWidth: 560, minHeight: 360, idealHeight: 460)
        .onAppear {
            active = true
            camera.start { error in
                Task { @MainActor in
                    guard active else { return }
                    message = error
                    ready = error == nil
                }
            }
        }
        .onDisappear {
            active = false
            camera.stop()
        }
    }

    private func capture() {
        capturing = true
        camera.capture { data in
            Task { @MainActor in
                guard active else { return }
                capturing = false
                if let data {
                    receive(data)
                    dismiss()
                } else {
                    message = "Das Foto konnte nicht aufgenommen werden. Versuche es erneut."
                }
            }
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewSurface { PreviewSurface(session: session) }
    func updateNSView(_ view: PreviewSurface, context: Context) {}

    final class PreviewSurface: NSView {
        private let preview: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            wantsLayer = true
            preview.videoGravity = .resizeAspect
            layer?.addSublayer(preview)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            preview.frame = bounds
        }
    }
}

#else
import UIKit

struct ScanCamera: UIViewControllerRepresentable {
    let receive: (Data?) -> Void
    let onFailure: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ScanCamera

        init(parent: ScanCamera) { self.parent = parent }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.receive(nil) }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage,
                  image.size.width > 0, image.size.height > 0 else {
                parent.onFailure()
                return
            }
            // Draw the oriented UIKit image into pixels before handing it to ImageIO.
            let scale = min(1, CGFloat(ScanImage.maximumSide) / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.95) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            parent.receive(data)
        }
    }
}
#endif
