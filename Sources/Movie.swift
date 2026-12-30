import Foundation
import AVFoundation
import CoreImage
import Vision

struct RecordingError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// A single pre-rendered, transparent image feeds both the floating camera and
// the encoder. A failed mask must never expose the original room.
final class Cutout {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let sequence = VNSequenceRequestHandler()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()

    func prepare(_ frame: CVPixelBuffer, removeBackground: Bool, mirror: Bool) throws -> CGImage {
        var mask: CIImage?
        if removeBackground {
            try sequence.perform([request], on: frame)
            guard let result = request.results?.first else {
                throw RecordingError("The camera mask is unavailable. Check the camera and try again.")
            }
            mask = CIImage(cvPixelBuffer: result.pixelBuffer, options: [.colorSpace: NSNull()])
        }
        return try render(CIImage(cvPixelBuffer: frame), mask: mask, mirror: mirror)
    }

    func render(_ image: CIImage, mask: CIImage?, mirror: Bool) throws -> CGImage {
        var foreground = image
        if let mask {
            let scale = CGAffineTransform(scaleX: image.extent.width / mask.extent.width,
                                          y: image.extent.height / mask.extent.height)
            let alpha = mask.clampedToExtent().transformed(by: scale).cropped(to: image.extent)
            foreground = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputMaskImageKey: alpha,
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: image.extent)
            ])
        }
        if mirror { foreground = foreground.oriented(.upMirrored) }
        let side = min(foreground.extent.width, foreground.extent.height)
        let crop = CGRect(x: floor(foreground.extent.midX - side / 2),
                          y: floor(foreground.extent.midY - side / 2), width: side, height: side)
        guard let output = context.createCGImage(foreground, from: crop, format: .BGRA8, colorSpace: sRGB) else {
            throw RecordingError("ReelFrame couldn’t render the camera image.")
        }
        return output
    }
}

struct CameraLayer {
    let image: CGImage
    let unitRect: CGRect
}

// All calls into a Movie are serialized by the recording queue. The session
// starts at the same clock time as the first video frame and the mic samples
// use the capture session's timestamps directly.
final class Movie {
    static let fps: Int32 = 30
    let url: URL
    let size: CGSize
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let origin: CMTime
    private var lastFrame: Int64 = -1
    private var hasAudio = false
    private var lastAudioTime: CMTime = .invalid

    init(url: URL, size: CGSize, withAudio: Bool, origin: CMTime) throws {
        self.url = url
        self.origin = origin
        self.size = size
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let w = Int(size.width), h = Int(size.height)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(18_000_000, max(1_500_000, w * h * 6)),
                AVVideoExpectedSourceFrameRateKey: Int(Self.fps),
                AVVideoMaxKeyFrameIntervalKey: Int(Self.fps * 2),
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ] as [String: Any]
        ])
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        guard writer.canAdd(video) else { throw RecordingError("H.264 encoding is unavailable for this area.") }
        writer.add(video)
        if withAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecordingError("AAC encoding is unavailable.") }
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        guard writer.startWriting() else {
            throw writer.error ?? RecordingError("Can’t create the MP4. Check the save folder and available space.")
        }
        writer.startSession(atSourceTime: origin)
    }

    private func checkWriting() throws {
        guard writer.status == .writing else {
            throw writer.error ?? RecordingError("The video encoder stopped unexpectedly.")
        }
    }

    @discardableResult
    func appendFrame(screen: CIImage, camera: CameraLayer?, at time: CMTime) throws -> Bool {
        try checkWriting()
        let tick = CMTimeConvertScale(time - origin, timescale: Self.fps, method: .roundHalfAwayFromZero)
        guard tick.isNumeric, tick.value > lastFrame, video.isReadyForMoreMediaData else { return false }
        guard let pool = adaptor.pixelBufferPool else { throw RecordingError("The video buffer is unavailable.") }
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { throw RecordingError("Not enough memory to render a video frame.") }
        let bounds = CGRect(origin: .zero, size: size)
        let scale = CGAffineTransform(scaleX: size.width / screen.extent.width, y: size.height / screen.extent.height)
        var image = screen.clampedToExtent().transformed(by: scale).cropped(to: bounds)
        if let camera {
            let rect = camera.unitRect.applying(CGAffineTransform(scaleX: size.width, y: size.height))
            let transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / CGFloat(camera.image.width), y: rect.height / CGFloat(camera.image.height))
            let presenter = CIImage(cgImage: camera.image).transformed(by: transform)
            image = presenter.composited(over: image).cropped(to: bounds)
        }
        context.render(image, to: pixelBuffer, bounds: bounds, colorSpace: sRGB)
        guard adaptor.append(pixelBuffer, withPresentationTime: origin + tick) else {
            throw writer.error ?? RecordingError("Couldn’t write the video frame.")
        }
        lastFrame = tick.value
        return true
    }

    func appendAudio(_ sample: CMSampleBuffer) throws {
        guard let audio, sample.isValid, sample.dataReadiness == .ready else { return }
        try checkWriting()
        let time = sample.presentationTimeStamp
        guard time.isNumeric, time >= origin, !lastAudioTime.isNumeric || time > lastAudioTime else { return }
        guard audio.isReadyForMoreMediaData, audio.append(sample) else {
            throw writer.error ?? RecordingError("Couldn’t keep up with the microphone. Close other apps and retry.")
        }
        hasAudio = true
        lastAudioTime = time
    }

    func finish(at time: CMTime, completion: @escaping (Result<URL, Error>) -> Void) {
        guard lastFrame >= 0, writer.status == .writing else {
            if writer.status == .writing { writer.cancelWriting() }
            completion(.failure(writer.error ?? RecordingError("No screen frames were recorded.")))
            return
        }
        writer.endSession(atSourceTime: max(time, origin + CMTime(value: lastFrame + 1, timescale: Self.fps)))
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [self] in
            if writer.status != .completed {
                completion(.failure(writer.error ?? RecordingError("Couldn’t finish saving the MP4.")))
            } else if audio != nil && !hasAudio {
                completion(.failure(RecordingError("Video saved without microphone audio at \(url.path). Check the mic input.")))
            } else {
                completion(.success(url))
            }
        }
    }
}
