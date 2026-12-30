import AVFoundation
import CoreImage
import ScreenCaptureKit

// Display capture excludes this entire process. The presenter is added once,
// from the same masked image as the live preview, at the movie's resolution.
// Install callbacks before start. The main actor owns the SCStream and all
// mutable media state is confined to queue.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Take {
        let file: URL
        let size: CGSize
        let audio: Bool
        let clock: CMClock
    }
    var started: (() -> Void)?
    var interrupted: ((Error) -> Void)?
    private let queue = DispatchQueue(label: "ReelFrame.video", qos: .userInitiated)
    @MainActor private var stream: SCStream?
    private var pending: Take?
    private var movie: Movie?
    private var clock = CMClockGetHostTimeClock()
    private var screen: CIImage?
    private var presenter: CameraLayer?
    private var timer: DispatchSourceTimer?
    private var failed = false
    private var lastWritten: Double = 0

    static func configuration(for area: Region, pointer: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = Int(area.output.width)
        config.height = Int(area.output.height)
        config.sourceRect = area.source
        config.showsCursor = pointer
        config.minimumFrameInterval = CMTime(value: 1, timescale: Movie.fps)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 5
        config.scalesToFit = true
        config.preservesAspectRatio = false
        config.capturesAudio = false
        config.captureMicrophone = false
        config.streamName = "ReelFrame"
        return config
    }

    @MainActor
    func start(area: Region, settings: Sources, url: URL, clock: CMClock) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == area.displayID }) else {
            throw RecordingError("Display disconnected. Please select an area again.")
        }
        let mine = content.applications.filter { $0.processID == getpid() }
        guard !mine.isEmpty else {
            throw RecordingError("Couldn’t exclude the controls from the recording. Reopen ReelFrame and try again.")
        }
        let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
        filter.includeMenuBar = true
        let stream = SCStream(filter: filter, configuration: Self.configuration(for: area, pointer: settings.pointer),
                              delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        prepare(Take(file: url, size: area.output, audio: settings.micOn, clock: clock))
        try await stream.startCapture()
        if Task.isCancelled {
            try? await stream.stopCapture()
            throw CancellationError()
        }
    }

    func prepare(_ take: Take) {
        queue.async { self.pending = take }
    }

    func setCamera(_ camera: CameraLayer) {
        queue.async { self.presenter = camera }
    }

    func receiveAudio(_ sample: CMSampleBuffer) {
        queue.async { [self] in
            guard !failed, let movie else { return }
            do { try movie.appendAudio(sample) } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        guard !failed else { return }
        failed = true
        timer?.cancel()
        interrupted?(error)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in
            if pending != nil || movie != nil { report(error) }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !failed, type == .screen, sample.isValid, pending != nil || movie != nil,
              let metadata = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = metadata.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .blank || status == .suspended || status == .stopped {
            report(RecordingError("The display stopped providing frames."))
            return
        }
        guard status == .complete || status == .started, let buffer = sample.imageBuffer else { return }
        receiveScreen(CIImage(cvPixelBuffer: buffer))
    }

    #if CHECKS
    func sendScreen(_ frame: CIImage) {
        queue.async { self.receiveScreen(frame) }
    }
    #endif

    private func receiveScreen(_ frame: CIImage) {
        guard !failed, pending != nil || movie != nil else { return }
        // Retain only the latest surface. An unchanged website may produce
        // no new frames for minutes while the presenter continues to move.
        screen = frame
        guard let take = pending else { return }
        pending = nil
        clock = take.clock
        let start = CMClockGetTime(clock)
        do {
            movie = try Movie(url: take.file, size: take.size, withAudio: take.audio, origin: start)
            lastWritten = ProcessInfo.processInfo.systemUptime
            tick(at: start)
            guard !failed else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1.0 / Double(Movie.fps),
                           repeating: 1.0 / Double(Movie.fps), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                autoreleasepool { self.tick(at: CMClockGetTime(self.clock)) }
            }
            self.timer = timer
            timer.resume()
            started?()
        } catch { report(error) }
    }

    private func tick(at time: CMTime) {
        guard let movie, let screen, !failed else { return }
        do {
            if try movie.appendFrame(screen: screen, camera: presenter, at: time) {
                lastWritten = ProcessInfo.processInfo.systemUptime
            } else if ProcessInfo.processInfo.systemUptime - lastWritten > 3 {
                report(RecordingError("Video encoding stalled. Check available disk space."))
            }
        } catch { report(error) }
    }

    @MainActor
    func stop() async throws -> URL? {
        let stream = self.stream
        self.stream = nil
        let result = Task { try? await stream?.stopCapture() }
        let url: URL? = try await withCheckedThrowingContinuation { result in
            queue.async { [self] in
                timer?.cancel()
                timer = nil
                pending = nil
                screen = nil
                presenter = nil
                guard let movie else { result.resume(returning: nil); return }
                self.movie = nil
                movie.finish(at: CMClockGetTime(clock)) { outcome in
                    result.resume(with: outcome.map { Optional($0) })
                }
            }
        }
        _ = await result.value
        return url
    }
}
