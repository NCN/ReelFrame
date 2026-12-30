import AppKit
import AVFoundation
import SwiftUI

enum Stage { case setup, access, drawing, preparing, preview, countdown, starting, recording, saving }

struct DeviceChoice: Identifiable {
    let id: String
    let name: String
}

@MainActor
final class Studio: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate {
    @Published var format: Format = .reel
    @Published var sources = Sources()
    @Published var cameras: [DeviceChoice] = []
    @Published var mics: [DeviceChoice] = []
    @Published var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/ReelFrame")
    @Published var recent: URL?
    @Published var stage: Stage = .setup
    @Published var area: Region?
    @Published var box: CameraBox?
    @Published var editing = false
    @Published var level = 0.0
    @Published var countdown = 3
    @Published var elapsed = 0

    private var setup: NSWindow!
    private var pickers = [FloatingPanel]()
    private var guide: FloatingPanel?
    private var camera: FloatingPanel?
    private var controls: FloatingPanel?
    private var status: NSStatusItem?
    private var recorder: Recorder?
    private var inputs: Inputs?
    private var clock: CMClock?
    private var launchTask: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var lastImage: Double?
    private var lastSound: Double?
    private var startedAt: Double?
    private var quitting = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private let prefs = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs.register(defaults: ["cutout": true, "mirror": true, "pointer": true])
        format = Format(rawValue: prefs.string(forKey: "format") ?? "") ?? .reel
        sources = Sources(cameraID: prefs.string(forKey: "camera") ?? "", micID: prefs.string(forKey: "mic") ?? "",
                          cutout: prefs.bool(forKey: "cutout"), mirror: prefs.bool(forKey: "mirror"),
                          pointer: prefs.bool(forKey: "pointer"))
        if let path = prefs.url(forKey: "folder") { folder = path }
        configureMenu()
        setup = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 456, height: 544),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        setup.title = "ReelFrame"
        setup.isReleasedWhenClosed = false
        setup.titlebarAppearsTransparent = true
        setup.titleVisibility = .hidden
        setup.isMovableByWindowBackground = true
        setup.backgroundColor = NSColor(srgbRed: 0.083, green: 0.091, blue: 0.11, alpha: 1)
        setup.appearance = NSAppearance(named: .darkAqua)
        setup.delegate = self
        setup.contentView = NSHostingView(rootView: SetupView(studio: self))
        setup.center()
        showSetup()
    }

    private func configureMenu() {
        let appMenu = NSMenu()
        let main = NSMenu()
        let item = main.addItem(withTitle: "ReelFrame", action: nil, keyEquivalent: "")
        item.submenu = appMenu
        appMenu.addItem(withTitle: "About ReelFrame", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit ReelFrame", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = main
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if stage == .saving || stage == .recording || stage == .starting {
            quitting = true
            finish()
            return .terminateLater
        }
        inputs?.stop()
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if stage == .setup { showSetup() } else { controls?.orderFrontRegardless() }
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if stage == .drawing { showSetup(); return }
        if let area, !NSScreen.screens.contains(where: {
            $0.displayID == area.displayID && $0.frame == area.screen && $0.backingScaleFactor == area.scale
        }) {
            finish(issue: "The display layout changed. Select the recording area again.")
        }
    }

    func refreshDevices() {
        func list(_ type: AVMediaType) -> [DeviceChoice] {
            Sources.devices(type).map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) }
        }
        cameras = list(.video)
        mics = list(.audio)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = "Save Here"
        panel.beginSheetModal(for: setup) { [weak self] result in
            if result == .OK, let url = panel.url {
                self?.folder = url
                self?.prefs.set(url, forKey: "folder")
            }
        }
    }

    private func showSetup() {
        pickers.forEach { $0.orderOut(nil) }
        pickers.removeAll()
        stage = .setup
        refreshDevices()
        setup.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func alert(_ title: String, _ detail: String, privacy: String? = nil) {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = detail
        if privacy != nil { dialog.addButton(withTitle: "Open System Settings") }
        dialog.addButton(withTitle: privacy == nil ? "OK" : "Cancel")
        dialog.beginSheetModal(for: setup) { response in
            if response == .alertFirstButtonReturn, let privacy,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(privacy)") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    var previous: Region? {
        guard let values = prefs.array(forKey: "area-\(format.id)") as? [Double], values.count == 7,
              let screen = NSScreen.screens.first(where: { Double($0.displayID) == values[0] }),
              screen.frame.width == values[1], screen.frame.height == values[2] else { return nil }
        let rect = CGRect(x: screen.frame.minX + values[3], y: screen.frame.minY + values[4],
                          width: values[5], height: values[6])
        let area = Region(displayID: screen.displayID, screen: screen.frame, rect: rect,
                          scale: screen.backingScaleFactor, format: format)
        return area.usable ? area : nil
    }

    func select(reuse: Bool = false) {
        guard stage == .setup else { return }
        prefs.set(format.id, forKey: "format")
        prefs.set(sources.cameraID, forKey: "camera")
        prefs.set(sources.micID, forKey: "mic")
        prefs.set(sources.cutout, forKey: "cutout")
        prefs.set(sources.mirror, forKey: "mirror")
        prefs.set(sources.pointer, forKey: "pointer")
        stage = .access
        Task {
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                stage = .setup
                alert("Allow screen recording", "Enable ReelFrame under Screen & System Audio Recording in Privacy & Security, then quit and reopen the app if prompted. ReelFrame only records audio from your chosen microphone.", privacy: "ScreenCapture")
                return
            }
            for (enabled, type, name, pane) in [(sources.cameraOn, AVMediaType.video, "Camera", "Camera"),
                                               (sources.micOn, AVMediaType.audio, "Microphone", "Microphone")] where enabled {
                guard await AVCaptureDevice.requestAccess(for: type) else {
                    stage = .setup
                    alert("\(name) access is off", "Enable ReelFrame in Privacy & Security → \(name), or choose Off for this input.", privacy: pane)
                    return
                }
            }
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            catch { stage = .setup; alert("Choose a different folder", error.localizedDescription); return }
            setup.orderOut(nil)
            if reuse, let previous { preview(previous) } else { drawArea() }
        }
    }

    private func drawArea() {
        stage = .drawing
        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let view = SelectionView(format: format, screen: screen)
            view.picked = { [weak self] area in self?.preview(area) }
            view.cancel = { [weak self] in self?.showSetup() }
            let picker = FloatingPanel(rect: screen.frame, view: view, interactive: true, level: 3, picker: true)
            pickers.append(picker)
            picker.makeKeyAndOrderFront(nil)
            picker.makeFirstResponder(view)
        }
    }

    private func preview(_ region: Region) {
        pickers.forEach { $0.orderOut(nil) }
        pickers.removeAll()
        guard let display = NSScreen.screens.first(where: { $0.displayID == region.displayID }) else {
            showSetup()
            return
        }
        let dimensions: [Double] = [Double(region.displayID), region.screen.width, region.screen.height,
                                    region.rect.minX - region.screen.minX, region.rect.minY - region.screen.minY,
                                    region.rect.width, region.rect.height]
        prefs.set(dimensions, forKey: "area-\(region.format.id)")
        area = region
        stage = .preparing
        elapsed = 0
        level = 0
        let frame = region.rect.insetBy(dx: -4, dy: -4)
        guide = FloatingPanel(rect: frame, view: FrameGuide(frame: .zero), interactive: false)
        guide?.orderFrontRegardless()
        if sources.cameraOn {
            var box = CameraBox(in: region.rect)
            if let saved = prefs.array(forKey: "box-\(format.id)") as? [Double], saved.count == 3 {
                box.resize(fraction: saved[0])
                box.move(to: CGPoint(x: region.rect.minX + saved[1] * region.rect.width,
                                     y: region.rect.minY + saved[2] * region.rect.height))
            }
            self.box = box
            let view = CameraView(box: box)
            view.changed = { [weak self] box in self?.place(box) }
            camera = FloatingPanel(rect: view.panelRect, view: view, interactive: true, level: 1)
            camera?.orderFrontRegardless()
            setEditing(true)
        }
        let size = Controls.size
        let rect = CGRect(origin: region.panelOrigin(size: size, visible: display.visibleFrame), size: size)
        let panel = FloatingPanel(rect: rect, view: NSHostingView(rootView: Controls(studio: self)),
                                  interactive: true, level: 2)
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.orderFrontRegardless()
        controls = panel
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(statusPressed)
        status = item
        updateStatus()
        startInputs()
    }

    private var cameraView: CameraView? { camera?.contentView as? CameraView }

    func place(_ newBox: CameraBox) {
        guard let view = cameraView else { return }
        box = newBox
        view.box = newBox
        camera?.setFrame(view.panelRect, display: true)
        view.needsDisplay = true
        syncCamera()
    }

    func setEditing(_ value: Bool) {
        editing = value
        cameraView?.editing = value
    }

    private func syncCamera() {
        if let image = cameraView?.image, let box, let area {
            recorder?.setCamera(CameraLayer(image: image, unitRect: area.normalized(box.rect)))
        }
    }

    private func startInputs() {
        let feed = Inputs(sources)
        let active = Recorder()
        recorder = active
        inputs = feed
        feed.onAudio = { [weak active] sample in active?.receiveAudio(sample) }
        feed.onPicture = { [weak self, weak active] image in
            DispatchQueue.main.async {
                guard let self, let active, self.recorder === active else { return }
                self.lastImage = self.now
                self.cameraView?.image = image
                self.syncCamera()
            }
        }
        feed.onMeter = { [weak self, weak active] value in
            DispatchQueue.main.async {
                guard let self, let active, self.recorder === active else { return }
                self.lastSound = self.now
                self.level = value
            }
        }
        let failure: (Error) -> Void = { [weak self, weak active] error in
            DispatchQueue.main.async {
                guard let self, let active, self.recorder === active else { return }
                self.finish(issue: error.localizedDescription)
            }
        }
        feed.onError = failure
        active.interrupted = failure
        active.started = { [weak self, weak active] in
            DispatchQueue.main.async {
                guard let self, let active, self.recorder === active, self.stage == .starting else { return }
                self.startedAt = self.now
                self.stage = .recording
                (self.guide?.contentView as? FrameGuide)?.recording = true
                self.updateStatus()
            }
        }
        launchTask = Task {
            do {
                let deviceClock = try await feed.start()
                guard !Task.isCancelled, recorder === active else { feed.stop(); return }
                clock = deviceClock
            } catch {
                if !Task.isCancelled { finish(issue: error.localizedDescription) }
            }
        }
        watch = Task {
            let began = now
            var opening: Double?
            while !Task.isCancelled {
                if stage == .preparing {
                    if clock != nil && (!sources.cameraOn || lastImage != nil) && (!sources.micOn || lastSound != nil) {
                        stage = .preview
                    } else if now - began > 18 {
                        finish(issue: "No signal from the selected camera or microphone. Check the inputs and try again.")
                        return
                    }
                }
                if stage == .starting {
                    if opening == nil { opening = now }
                    if now - (opening ?? now) > 14 {
                        finish(issue: "No screen frames arrived. Check Screen Recording access and reopen ReelFrame.")
                        return
                    }
                }
                if (lastSound.map { now - $0 > 5 } ?? false) || (lastImage.map { now - $0 > 5 } ?? false) {
                    finish(issue: "Camera or microphone signal lost. Reconnect the device before recording again.")
                    return
                }
                if stage == .recording, let startedAt {
                    let seconds = Int(now - startedAt)
                    if seconds != elapsed { elapsed = seconds }
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func updateStatus() {
        let live = stage == .recording
        status?.button?.image = NSImage(systemSymbolName: live ? "stop.circle.fill" : "viewfinder",
                                       accessibilityDescription: live ? "Stop and save" : "Show ReelFrame controls")
        status?.button?.contentTintColor = live ? .recordRed : nil
        status?.button?.toolTip = live ? "Stop and save recording" : "Show ReelFrame controls"
    }

    @objc private func statusPressed() {
        if stage == .recording { finish() } else { controls?.orderFrontRegardless() }
    }

    func record() {
        guard stage == .preview, let area, let clock, let recorder else { return }
        setEditing(false)
        stage = .countdown
        countdown = 3
        launchTask = Task {
            do {
                for number in (1...3).reversed() {
                    countdown = number
                    try await Task.sleep(for: .seconds(1))
                }
                try Task.checkCancellation()
                stage = .starting
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                let name = "ReelFrame \(formatter.string(from: Date()))"
                var url = folder.appendingPathComponent(name + ".mp4")
                if FileManager.default.fileExists(atPath: url.path) {
                    url = folder.appendingPathComponent(name + " \(UUID().uuidString.prefix(6)).mp4")
                }
                try await recorder.start(area: area, settings: sources, url: url, clock: clock)
            } catch {
                if !Task.isCancelled { finish(issue: error.localizedDescription) }
            }
        }
    }

    func cancelCountdown() {
        guard stage == .countdown else { return }
        launchTask?.cancel()
        stage = .preview
    }

    func finish(issue: String? = nil) {
        guard stage != .saving, let active = recorder else { return }
        launchTask?.cancel()
        watch?.cancel()
        stage = .saving
        updateStatus()
        if let box, let area {
            let rect = area.normalized(box.rect)
            prefs.set([box.fraction, rect.minX, rect.minY], forKey: "box-\(area.format.id)")
        }
        recorder = nil
        setEditing(false)
        Task {
            var problem = issue
            var saved: URL?
            do { saved = try await active.stop() }
            catch { problem = error.localizedDescription }
            inputs?.stop()
            inputs = nil
            clock = nil
            lastImage = nil
            lastSound = nil
            startedAt = nil
            if let status { NSStatusBar.system.removeStatusItem(status) }
            status = nil
            [guide, controls, camera].forEach { $0?.orderOut(nil) }
            guide = nil
            controls = nil
            camera = nil
            box = nil
            area = nil
            if let saved { recent = saved }
            if quitting && problem == nil {
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            if quitting { quitting = false; NSApp.reply(toApplicationShouldTerminate: false) }
            showSetup()
            if let problem {
                alert(saved == nil ? "Capture stopped" : "Recording interrupted",
                      problem + (saved.map { "\n\nSaved the partial recording to \($0.path)." } ?? ""))
            }
        }
    }
}
