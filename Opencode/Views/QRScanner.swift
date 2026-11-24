@preconcurrency import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// Cámara de la hoja de emparejamiento: solo lee códigos QR y entrega el texto
/// una vez cada pocos segundos para no encadenar reintentos con el mismo QR.
@MainActor
final class QRScanner: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var torchAvailable = false
    @Published private(set) var isTorchOn = false
    @Published private(set) var failure: String?

    let session = AVCaptureSession()

    var onCode: ((String) -> Void)?

    private let output = AVCaptureMetadataOutput()
    private let queue = DispatchQueue(label: "com.salva.Opencode.qr")
    private var device: AVCaptureDevice?
    private var configured = false
    private var lastCode: String?
    private var lastCodeDate = Date.distantPast

    func start() {
        if !configured {
            configure()
        }
        guard configured, !isRunning else { return }

        isRunning = true
        let session = self.session
        queue.async {
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stop() {
        guard isRunning else { return }

        isRunning = false
        setTorch(false)

        let session = self.session
        queue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    func toggleTorch() {
        setTorch(!isTorchOn)
    }

    private func setTorch(_ on: Bool) {
        guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else {
            return
        }

        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
        isTorchOn = on
    }

    private func configure() {
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)

        guard let camera else {
            failure = "Este dispositivo no tiene cámara. Escribe la dirección a mano."
            return
        }

        guard let input = try? AVCaptureDeviceInput(device: camera) else {
            failure = "No se pudo abrir la cámara. Escribe la dirección a mano."
            return
        }

        session.beginConfiguration()
        session.sessionPreset = .high

        if session.canAddInput(input) {
            session.addInput(input)
        }

        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)

            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            } else {
                failure = "La cámara no admite códigos QR."
            }
        }

        session.commitConfiguration()

        device = camera
        torchAvailable = camera.hasTorch
        configured = failure == nil
    }

    private func deliver(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed == lastCode, Date().timeIntervalSince(lastCodeDate) < 3 {
            return
        }

        lastCode = trimmed
        lastCodeDate = Date()
        onCode?(trimmed)
    }
}

extension QRScanner: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else {
            return
        }

        Task { @MainActor [weak self] in
            self?.deliver(value)
        }
    }
}

struct QRCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as? AVCaptureVideoPreviewLayer ?? AVCaptureVideoPreviewLayer()
        }
    }
}

/// Lee un QR de una foto: sirve para el QR que se tiene en una captura de
/// pantalla o en la pantalla del ordenador.
enum QRPhotoDecoder {
    static func decode(_ data: Data) -> String? {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else { return nil }

        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )

        let features = detector?.features(in: CIImage(cgImage: cgImage)) ?? []
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }
}

/// Genera el QR del servidor activo para emparejar otro dispositivo.
enum QRCode {
    static func image(for text: String, scale: CGFloat = 8) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }

        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")

        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        return UIImage(cgImage: cgImage)
    }
}
