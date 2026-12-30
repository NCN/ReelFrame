import AVFoundation
import CoreImage
import Foundation

struct Sources {
    static let off = "off"
    var cameraID = ""
    var micID = ""
    var cutout = true
    var mirror = true
    var pointer = true
    var cameraOn: Bool { cameraID != Self.off }
    var micOn: Bool { micID != Self.off }

    static func devices(_ type: AVMediaType) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = type == .video
            ? [.builtInWideAngleCamera, .external, .continuityCamera] : [.microphone, .external]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: type, position: .unspecified).devices
    }

    static func resolve(_ id: String, _ type: AVMediaType) throws -> AVCaptureDevice {
        let device = id.isEmpty ? AVCaptureDevice.default(for: type) : AVCaptureDevice(uniqueID: id)
        guard let device, device.isConnected, device.hasMediaType(type) else {
            let name = type == .video ? "camera" : "microphone"
            throw RecordingError("The selected \(name) isn’t available. Connect it, choose another, or turn it off.")
        }
        return device
    }
}

// The camera and mic run in preview so the user can check framing and levels.
// AVFoundation supplies a common clock, even with a separate USB microphone.
// Install callbacks before start. Only configuration touches the session,
// vision owns the mask, and mic owns the level meter.
final class Inputs: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let configuration = DispatchQueue(label: "ReelFrame.devices", qos: .userInitiated)
    private let vision = DispatchQueue(label: "ReelFrame.cutout", qos: .userInitiated)
    private let mic = DispatchQueue(label: "ReelFrame.mic", qos: .userInitiated)
    private let processor = Cutout()
    private let settings: Sources
    private var lastMeter = 0.0
    private var failedMask = false
    var onPicture: ((CGImage) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    var onMeter: ((Double) -> Void)?
    var onError: ((Error) -> Void)?

    init(_ settings: Sources) { self.settings = settings }

    private func connect(_ id: String, _ type: AVMediaType) throws {
        let device = try Sources.resolve(id, type)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw RecordingError("Can’t connect to \(device.localizedName). Check whether it’s in use.")
        }
        session.addInput(input)
    }

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if settings.cameraOn {
            try connect(settings.cameraID, .video)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: vision)
            guard session.canAddOutput(output) else { throw RecordingError("Camera output unavailable.") }
            session.addOutput(output)
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        if settings.micOn {
            try connect(settings.micID, .audio)
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            output.setSampleBufferDelegate(self, queue: mic)
            guard session.canAddOutput(output) else { throw RecordingError("Microphone output unavailable.") }
            session.addOutput(output)
        }
    }

    func start() async throws -> CMClock {
        guard settings.cameraOn || settings.micOn else { return CMClockGetHostTimeClock() }
        return try await withCheckedThrowingContinuation { result in
            configuration.async { [self] in
                do {
                    try configure()
                    session.startRunning()
                    guard session.isRunning else {
                        throw RecordingError("Couldn’t start the selected devices. Check access in System Settings.")
                    }
                    result.resume(returning: session.synchronizationClock ?? CMClockGetHostTimeClock())
                } catch { result.resume(throwing: error) }
            }
        }
    }

    func stop() {
        configuration.async { [self] in
            if session.isRunning { session.stopRunning() }
            for output in session.outputs {
                (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
                (output as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            onAudio?(sampleBuffer)
            let time = ProcessInfo.processInfo.systemUptime
            if time - lastMeter >= 0.065 {
                lastMeter = time
                let db = connection.audioChannels.first?.averagePowerLevel ?? -80
                onMeter?(min(1, max(0, (Double(db) + 55) / 54)))
            }
        } else if !failedMask, let pixelBuffer = sampleBuffer.imageBuffer {
            do {
                let image = try processor.prepare(pixelBuffer, removeBackground: settings.cutout, mirror: settings.mirror)
                onPicture?(image)
            } catch {
                failedMask = true
                onError?(RecordingError("Couldn’t process the camera. \(error.localizedDescription)"))
            }
        }
    }
}
