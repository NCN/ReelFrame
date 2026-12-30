import AVFoundation
import CoreImage
import ScreenCaptureKit

func require(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    if !value() { fatalError("Check failed at line \(line) — \(message)") }
}

func checkLayout() {
    let screen = CGRect(x: -1512, y: 180, width: 1512, height: 982)
    for format in Format.allCases {
        for a in [-1.0, 1.0] {
            for b in [-1.0, 1.0] {
                let start = CGPoint(x: screen.midX, y: screen.midY)
                let end = CGPoint(x: start.x + a * 1100, y: start.y + b * 900)
                let frame = format.selection(from: start, to: end, on: screen)
                let area = Region(displayID: 2, screen: screen, rect: frame, scale: 2, format: format)
                require(area.usable, "clamped to display")
                require(area.source.minY == screen.maxY - frame.maxY, "top-down source")
                require(area.source.minX == frame.minX - screen.minX, "local source")
                if let size = format.resolution {
                    require(abs(size.width / size.height - frame.width / frame.height) < 0.00001, "locked aspect")
                }
                for dimension in [area.output.width, area.output.height] {
                    require(dimension <= 1920 && Int(dimension) % 2 == 0, "even output size")
                }
                for corner in CameraBox.Corner.allCases {
                    var box = CameraBox(in: frame)
                    box.move(to: end)
                    box.drag(corner, to: start)
                    require(frame.insetBy(dx: -0.01, dy: -0.01).contains(box.rect), "bounded drag")
                    box.resize(fraction: 7)
                    require(frame.insetBy(dx: -0.01, dy: -0.01).contains(box.rect), "bounded scale")
                    require(box.rect.width == box.rect.height, "square camera")
                }
            }
        }
    }
    let area = Region(displayID: 2, screen: screen, rect: CGRect(x: -1450, y: 202, width: 450, height: 800),
                      scale: 2, format: .reel)
    require(area.source == CGRect(x: 62, y: 160, width: 450, height: 800), "external display")
    let config = Recorder.configuration(for: area, pointer: false)
    require(config.sourceRect == area.source && config.width == 1080 && config.height == 1920, "capture geometry")
    require(!config.showsCursor && !config.capturesAudio && !config.captureMicrophone, "only selected audio path")
    print("Passed layout and stream configuration")
}

func audioBuffer(at time: CMTime) throws -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 1, interleaved: true)!
    let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
    samples.frameLength = 1600
    // Deterministic nonmusical test pulse at the start of each block.
    for index in 0..<1600 {
        samples.int16ChannelData![0][index] = index < 15 ? 2000 : 0
    }
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                    presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var output: CMSampleBuffer?
    let result = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                                      makeDataReadyCallback: nil, refcon: nil,
                                      formatDescription: format.formatDescription, sampleCount: 1600,
                                      sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                      sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &output)
    guard result == noErr, let output,
          CMSampleBufferSetDataBufferFromAudioBufferList(output, blockBufferAllocator: kCFAllocatorDefault,
                blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: samples.audioBufferList) == noErr,
          CMSampleBufferSetDataReady(output) == noErr else { throw RecordingError("Invalid PCM fixture") }
    return output
}

func rgba(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 4)
    CIContext().render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return bytes
}

func solid(_ color: CIColor, _ size: CGSize) -> CIImage {
    CIImage(color: color).cropped(to: CGRect(origin: .zero, size: size))
}

func checkMovie(_ folder: URL, withMic: Bool) async throws {
    let size = withMic ? Format.reel.resolution! : CGSize(width: 480, height: 270)
    let screen = solid(.blue, size)
    let white = solid(.white, CGSize(width: 16, height: 32))
    let mask = white.composited(over: solid(.black, CGSize(width: 32, height: 32)))
    let camera = try Cutout().render(solid(.red, CGSize(width: 128, height: 128)), mask: mask, mirror: true)
    let image = CIImage(cgImage: camera)
    require(rgba(image, 10, 64)[3] < 5 && rgba(image, 118, 64)[3] > 250, "mirrored alpha")
    let url = folder.appendingPathComponent(withMic ? "reel.mp4" : "silent.mp4")
    let origin = CMTime(value: 12_345_678, timescale: 1000)
    let movie = try Movie(url: url, size: size, withAudio: withMic, origin: origin)
    let count = withMic ? 45 : 10
    for frame in 0..<count {
        let time = origin + CMTime(value: Int64(frame), timescale: 30)
        var box = CameraBox(in: CGRect(origin: .zero, size: size))
        box.resize(fraction: frame < 20 ? 0.5 : 0.75)
        box.move(to: frame < 20 ? .zero : CGPoint(x: size.width, y: size.height))
        let area = Region(displayID: 0, screen: box.bounds, rect: box.bounds, scale: 1, format: .free)
        let layer = CameraLayer(image: camera, unitRect: area.normalized(box.rect))
        var attempts = 0
        while try !movie.appendFrame(screen: screen, camera: withMic ? layer : nil, at: time) {
            attempts += 1
            require(attempts < 100, "encoder ready")
            try await Task.sleep(for: .milliseconds(10))
        }
        if withMic { try movie.appendAudio(audioBuffer(at: time)) }
        try await Task.sleep(for: .milliseconds(20))
    }
    let saved: URL = try await withCheckedThrowingContinuation { result in
        movie.finish(at: origin + CMTime(value: Int64(count), timescale: 30)) { result.resume(with: $0) }
    }
    let asset = AVURLAsset(url: saved)
    let duration = try await asset.load(.duration)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    let naturalSize = try await tracks.first?.load(.naturalSize)
    require(audio.count == (withMic ? 1 : 0), "audio track count")
    require(tracks.count == 1 && naturalSize == size, "output dimensions")
    require(abs(duration.seconds - Double(count) / 30) < 0.06, "duration \(duration)")
    if withMic {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let first = try await generator.image(at: CMTime(value: 3, timescale: 30)).image
        let last = try await generator.image(at: CMTime(value: 30, timescale: 30)).image
        let a = CIImage(cgImage: first), b = CIImage(cgImage: last)
        require(rgba(a, 425, 240)[0] > 200 && rgba(a, 120, 240)[2] > 200, "foreground and alpha")
        require(rgba(b, 425, 240)[2] > 200 && rgba(b, 930, 1480)[0] > 200, "camera move on static desktop")
    }
    print("Passed \(size.dimensions), \(audio.count) audio track(s), \(duration.seconds) s — \(saved.path)")
}

// Drive the live queue and timer from only one static screen sample. Use the
// system clock just like an input session, without opening any devices.
func checkRealTime(_ folder: URL) async throws {
    let url = folder.appendingPathComponent("timed.mp4")
    let recorder = Recorder()
    let clock = CMClockGetHostTimeClock()
    let size = Format.reel.resolution!
    let screen = solid(.blue, size)
    let camera = try Cutout().render(solid(.red, CGSize(width: 720, height: 720)), mask: nil, mirror: false)
    let ready = DispatchSemaphore(value: 0)
    recorder.started = { ready.signal() }
    recorder.interrupted = { error in fatalError("Unexpected interrupt \(error)") }
    recorder.prepare(Recorder.Take(file: url, size: size, audio: true, clock: clock))
    recorder.setCamera(CameraLayer(image: camera, unitRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.28125)))
    recorder.sendScreen(screen)
    require(ready.wait(timeout: .now() + 5) == .success, "first frame")
    let origin = CMClockGetTime(clock)
    for tick in 0..<45 {
        let timestamp = origin + CMTime(value: Int64(tick), timescale: 30)
        let delay = (timestamp - CMClockGetTime(clock)).seconds
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        if tick == 20 {
            recorder.setCamera(CameraLayer(image: camera, unitRect: CGRect(x: 0.5, y: 0.6, width: 0.5, height: 0.28125)))
        }
        recorder.receiveAudio(try audioBuffer(at: timestamp))
    }
    try await Task.sleep(for: .milliseconds(34))
    let result = try await recorder.stop()
    require(result == url, "file saved after stop")
    let asset = AVURLAsset(url: url)
    let video = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let duration = try await asset.load(.duration)
    let rate = try await video.first?.load(.nominalFrameRate) ?? 0
    let range = try await audio.first?.load(.timeRange)
    require(duration.seconds >= 1.46 && duration.seconds < 3, "real-time duration")
    require((range?.duration.seconds ?? 0) > 1.4 && rate > 22, "real-time audio and video")
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 15)
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 15)
    let first = try await generator.image(at: CMTime(value: 3, timescale: 10)).image
    let last = try await generator.image(at: duration - CMTime(value: 3, timescale: 10)).image
    require(rgba(CIImage(cgImage: first), 200, 220)[0] > 200, "initial live placement")
    require(rgba(CIImage(cgImage: last), 820, 1400)[0] > 200, "updated live placement")
    print("Passed real-time static screen test, \(duration.seconds) s at \(rate) fps")
}

@main
struct Checks {
    static func main() async throws {
        checkLayout()
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try await checkMovie(folder, withMic: true)
        try await checkMovie(folder, withMic: false)
        try await checkRealTime(folder)
    }
}
