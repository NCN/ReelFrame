import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

extension NSColor {
    static let frameMint = NSColor(srgbRed: 0.40, green: 0.94, blue: 0.79, alpha: 1)
    static let recordRed = NSColor(srgbRed: 1, green: 0.39, blue: 0.40, alpha: 1)
}

final class FloatingPanel: NSPanel {
    init(rect: CGRect, view: NSView, interactive: Bool, level: Int = 0, picker: Bool = false) {
        super.init(contentRect: rect, styleMask: picker ? [.borderless] : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = !interactive
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + level)
        contentView = view
        setFrame(rect, display: true)
    }
    override var canBecomeKey: Bool { !styleMask.contains(.nonactivatingPanel) }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private func outline(_ rect: CGRect, color: NSColor, handles: Bool) {
    let stroke = NSBezierPath(rect: rect)
    stroke.lineWidth = 3
    NSColor.black.withAlphaComponent(0.48).setStroke()
    stroke.stroke()
    color.setStroke()
    stroke.lineWidth = 1.5
    stroke.stroke()
    if handles {
        for corner in CameraBox.Corner.allCases {
            let center = corner.point(in: rect)
            let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
            dot.lineWidth = 2
            NSColor.black.withAlphaComponent(0.75).setStroke()
            dot.stroke()
            color.setFill()
            dot.fill()
        }
    }
}

final class SelectionView: NSView {
    private let format: Format
    private let screen: NSScreen
    private var anchor: CGPoint?
    private var selection = CGRect.zero
    private var tooSmall = false
    var picked: ((Region) -> Void)?
    var cancel: (() -> Void)?

    init(format: Format, screen: NSScreen) {
        self.format = format
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel?() } else { super.keyDown(with: event) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        tooSmall = false
        anchor = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        selection = format.selection(from: anchor, to: convert(event.locationInWindow, from: nil), on: bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        anchor = nil
        let rect = selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        let region = Region(displayID: screen.displayID, screen: screen.frame, rect: rect,
                            scale: screen.backingScaleFactor, format: format)
        if region.usable {
            picked?(region)
        } else {
            selection = .zero
            tooSmall = true
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using: .copy)
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if !selection.isEmpty { shade.appendRect(selection) }
        NSColor.black.withAlphaComponent(0.38).setFill()
        shade.fill()
        let message: String
        var x = bounds.midX, y = bounds.midY
        if selection.isEmpty {
            let action = tooSmall ? "Drag a larger area" : "Drag to frame your screen"
            message = "\(format.rawValue)    ·    \(action)      esc to cancel"
        } else {
            outline(selection, color: .frameMint, handles: true)
            let thirds = NSBezierPath()
            for i in [1.0/3.0, 2.0/3.0] {
                let u = selection.minX + selection.width * i, v = selection.minY + selection.height * i
                thirds.move(to: CGPoint(x: u, y: selection.minY))
                thirds.line(to: CGPoint(x: u, y: selection.maxY))
                thirds.move(to: CGPoint(x: selection.minX, y: v))
                thirds.line(to: CGPoint(x: selection.maxX, y: v))
            }
            NSColor.white.withAlphaComponent(0.34).setStroke()
            thirds.lineWidth = 0.75
            thirds.stroke()
            message = "\(format.rawValue)    ·    \(selection.size.dimensions) pt"
            x = selection.midX
            y = selection.maxY + 28
            if y > bounds.maxY - 46 { y = selection.minY - 30 }
        }
        let label = NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white
        ])
        let w = ceil(label.size().width) + 36
        let tag = CGRect(x: min(bounds.maxX - w - 10, max(10, x - w / 2)),
                         y: min(bounds.maxY - 70, max(12, y - 20)), width: w, height: 40)
        NSColor(white: 0.06, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: tag, xRadius: 13, yRadius: 13).fill()
        label.draw(at: CGPoint(x: tag.minX + 18, y: tag.midY - label.size().height / 2))
    }
}

final class FrameGuide: NSView {
    var recording = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using: .copy)
        outline(bounds.insetBy(dx: 3, dy: 3), color: recording ? .recordRed : .frameMint, handles: false)
    }
}

// Only this square receives clicks while the camera is unlocked. It becomes
// click-through when recording starts, so the app underneath stays usable.
final class CameraView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    var editing = true {
        didSet {
            window?.ignoresMouseEvents = !editing
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    var box: CameraBox
    private var dragOrigin: CGPoint = .zero
    private var dragBox: CameraBox?
    private var draggedCorner: CameraBox.Corner?
    var changed: ((CameraBox) -> Void)?
    var panelRect: CGRect { box.rect.insetBy(dx: -7, dy: -7) }

    init(box: CameraBox) {
        self.box = box
        super.init(frame: CGRect(origin: .zero, size: box.rect.insetBy(dx: -7, dy: -7).size))
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        guard editing else { return }
        addCursorRect(bounds, cursor: .openHand)
        for corner in CameraBox.Corner.allCases {
            let p = corner.point(in: bounds.insetBy(dx: 7, dy: 7))
            let hit = CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20).intersection(bounds)
            addCursorRect(hit, cursor: .crosshair)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using: .copy)
        let rect = bounds.insetBy(dx: 7, dy: 7)
        // A completely transparent pixel in a borderless window can pass
        // clicks through. Keep empty parts of the edit box draggable too.
        if editing {
            NSColor(white: 0, alpha: 0.01).setFill()
            rect.fill()
        }
        if let image {
            NSGraphicsContext.current?.cgContext.draw(image, in: rect)
        }
        if editing { outline(rect, color: .white, handles: true) }
    }
    override func mouseDown(with event: NSEvent) {
        dragOrigin = NSEvent.mouseLocation
        dragBox = box
        draggedCorner = CameraBox.Corner.allCases.first {
            let p = $0.point(in: box.rect)
            return hypot(p.x - dragOrigin.x, p.y - dragOrigin.y) < 15
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard editing, var next = dragBox else { return }
        let dx = NSEvent.mouseLocation.x - dragOrigin.x, dy = NSEvent.mouseLocation.y - dragOrigin.y
        if let corner = draggedCorner {
            let p = corner.point(in: next.rect)
            next.drag(corner, to: CGPoint(x: p.x + dx, y: p.y + dy))
        } else {
            next.move(to: CGPoint(x: next.rect.minX + dx, y: next.rect.minY + dy))
        }
        changed?(next)
    }
    override func mouseUp(with event: NSEvent) { dragBox = nil }
}
