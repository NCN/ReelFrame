import SwiftUI
import AppKit

// Only render the app's own offscreen views. This never starts a capture
// session, asks for permissions, or reads pixels from the user's desktop.
@main
struct Windows {
    @MainActor
    static func snapshot(_ view: NSView, _ name: String) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(name).png"))
        print("Rendered \(name)  \(view.bounds)")
    }

    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        let studio = Studio()
        // The same discovery calls as launch. Don't open the devices or
        // persist the user's device names in the snapshots.
        studio.refreshDevices()
        precondition(studio.stage == .setup && studio.format == .reel)
        print("Device discovery completed without starting a capture session")
        let start = NSHostingView(rootView: SetupView(studio: studio))
        let setup = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 456, height: 544),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        setup.titlebarAppearsTransparent = true
        setup.titleVisibility = .hidden
        setup.appearance = NSAppearance(named: .darkAqua)
        setup.contentView = start
        try snapshot(start, "setup")
        let display = NSScreen.main!
        let view = SelectionView(format: .reel, screen: display)
        let picker = FloatingPanel(rect: display.frame, view: view, interactive: true, level: 3, picker: true)
        view.picked = { studio.area = $0 }
        func event(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                               windowNumber: picker.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 100, y: 80)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 300, y: 560)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 300, y: 560)))
        guard let area = studio.area, area.rect.size == CGSize(width: 270, height: 480) else {
            throw RecordingError("Picker drag failed")
        }
        let box = CameraBox(in: area.rect)
        studio.box = box
        let overlay = CameraView(box: box)
        let panel = FloatingPanel(rect: overlay.panelRect, view: overlay, interactive: true)
        precondition(abs(box.rect.width + 14 - overlay.bounds.width) < 1)
        let border = FrameGuide(frame: .zero)
        let guide = FloatingPanel(rect: area.rect.insetBy(dx: -4, dy: -4), view: border, interactive: false)
        precondition(border.frame.width == 278 && guide.ignoresMouseEvents)
        overlay.editing = false
        precondition(panel.ignoresMouseEvents)
        overlay.editing = true
        precondition(!panel.ignoresMouseEvents)
        precondition(panel.styleMask.contains(.nonactivatingPanel))
        studio.stage = .preview
        studio.editing = true
        studio.level = 0.65
        let controls = NSHostingView(rootView: Controls(studio: studio))
        let controlPanel = FloatingPanel(rect: CGRect(origin: .zero, size: Controls.size),
                                         view: controls, interactive: true, level: 2)
        try snapshot(controls, "preview")
        studio.stage = .recording
        studio.editing = false
        studio.elapsed = 70
        try snapshot(controls, "recording")
        studio.stage = .countdown
        studio.cancelCountdown()
        precondition(studio.stage == .preview)
        withExtendedLifetime([setup, picker, panel, controlPanel]) {}
        print("Passed selection and click-through checks")
        if CommandLine.arguments.count > 1 {
            try checkVision(URL(fileURLWithPath: CommandLine.arguments[1]))
        }
    }

    // Optional fixture is skimage.data.astronaut (512 × 512, NASA, public domain).
    static func checkVision(_ url: URL) throws {
        guard let image = CIImage(contentsOf: url) else { throw RecordingError("Invalid fixture") }
        let context = CIContext()
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 512, 512, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw RecordingError("No pixel buffer") }
        context.render(image, to: buffer)
        let cutout = try Cutout().prepare(buffer, removeBackground: true, mirror: false)
        let mask = CIImage(cgImage: cutout)
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(mask, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return pixel[3]
        }
        let face = alpha(220, 400)
        let background = alpha(35, 460)
        print("Vision alpha, face \(face), background \(background)")
        guard face > 210 && background < 30 else {
            throw RecordingError("Vision alpha, face \(face), background \(background)")
        }
    }
}
