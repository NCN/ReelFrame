import Foundation
import CoreGraphics

enum Format: String, CaseIterable, Identifiable {
    case reel = "9:16", portrait = "4:5", square = "1:1", wide = "16:9", free = "Free"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .reel: "Reels"
        case .portrait: "Portrait"
        case .square: "Square"
        case .wide: "Wide"
        case .free: "Custom"
        }
    }
    var resolution: CGSize? {
        switch self {
        case .reel: CGSize(width: 1080, height: 1920)
        case .portrait: CGSize(width: 1080, height: 1350)
        case .square: CGSize(width: 1080, height: 1080)
        case .wide: CGSize(width: 1920, height: 1080)
        case .free: nil
        }
    }

    // Work in AppKit points throughout. Use the larger drag axis so a mostly
    // vertical drag can define a reel, and let every corner be the anchor.
    func selection(from start: CGPoint, to end: CGPoint, on display: CGRect) -> CGRect {
        let dx = end.x - start.x, dy = end.y - start.y
        let availableX = dx < 0 ? start.x - display.minX : display.maxX - start.x
        let availableY = dy < 0 ? start.y - display.minY : display.maxY - start.y
        var width = min(availableX, abs(dx))
        var height = min(availableY, abs(dy))
        if let resolution {
            let ratio = resolution.width / resolution.height
            height = min(max(height, width / ratio), availableY, availableX / ratio)
            width = height * ratio
        }
        return CGRect(x: dx < 0 ? start.x - width : start.x,
                      y: dy < 0 ? start.y - height : start.y,
                      width: width, height: height)
    }

    func output(for screenSize: CGSize, scale: CGFloat) -> CGSize {
        if let resolution { return resolution }
        let factor = min(scale, 1920 / max(screenSize.width, screenSize.height))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * factor / 2).rounded() * 2) }
        return CGSize(width: even(screenSize.width), height: even(screenSize.height))
    }
}

extension CGSize {
    var dimensions: String { "\(Int(width.rounded())) × \(Int(height.rounded()))" }
}

struct Region {
    let displayID: CGDirectDisplayID
    let screen: CGRect
    let rect: CGRect
    let scale: CGFloat
    let format: Format
    var output: CGSize { format.output(for: rect.size, scale: scale) }

    // ScreenCaptureKit's sourceRect is in display-local points from the top
    // left. AppKit and Core Image both use a bottom-left origin.
    var source: CGRect {
        CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }
    func normalized(_ box: CGRect) -> CGRect {
        CGRect(x: (box.minX - rect.minX) / rect.width, y: (box.minY - rect.minY) / rect.height,
               width: box.width / rect.width, height: box.height / rect.height)
    }
    var usable: Bool {
        min(rect.width, rect.height) >= 80 && screen.insetBy(dx: -0.01, dy: -0.01).contains(rect)
    }

    func panelOrigin(size: CGSize, visible: CGRect) -> CGPoint {
        let gap: CGFloat = 14
        var x = rect.maxX + gap, y = rect.maxY - size.height
        if x + size.width > visible.maxX {
            if rect.minX - gap - size.width >= visible.minX {
                x = rect.minX - size.width - gap
            } else if rect.minY - gap - size.height >= visible.minY {
                y = rect.minY - size.height - gap
                x = rect.midX - size.width / 2
            } else if rect.maxY + gap + size.height <= visible.maxY {
                y = rect.maxY + gap
                x = rect.midX - size.width / 2
            } else {
                x = visible.minX + gap
            }
        }
        return CGPoint(x: max(visible.minX, min(visible.maxX - size.width, x)),
                       y: max(visible.minY, min(visible.maxY - size.height, y)))
    }
}

struct CameraBox {
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var left: Bool { self == .topLeft || self == .bottomLeft }
        var bottom: Bool { self == .bottomLeft || self == .bottomRight }
        func point(in rect: CGRect) -> CGPoint {
            CGPoint(x: left ? rect.minX : rect.maxX, y: bottom ? rect.minY : rect.maxY)
        }
    }

    let bounds: CGRect
    private(set) var rect: CGRect
    var limit: CGFloat { min(bounds.width, bounds.height) }
    var minimum: CGFloat { max(44, limit * 0.15) }
    var fraction: CGFloat { rect.width / limit }

    init(in bounds: CGRect) {
        self.bounds = bounds
        let side = max(44, min(bounds.width, bounds.height) * (bounds.height > bounds.width ? 0.68 : 0.45))
        rect = CGRect(x: bounds.maxX - side, y: bounds.minY, width: side, height: side)
    }

    mutating func move(to point: CGPoint) {
        rect.origin = CGPoint(x: max(bounds.minX, min(point.x, bounds.maxX - rect.width)),
                              y: max(bounds.minY, min(point.y, bounds.maxY - rect.height)))
    }

    mutating func resize(fraction: CGFloat) {
        let side = min(limit, max(minimum, limit * fraction))
        // Preserve a pinned edge, including the lower edge of a talking head.
        let fx = (rect.midX - bounds.minX) / bounds.width
        let fy = (rect.midY - bounds.minY) / bounds.height
        let x = rect.minX <= bounds.minX ? bounds.minX :
            rect.maxX >= bounds.maxX ? bounds.maxX - side : bounds.minX + fx * bounds.width - side / 2
        let y = rect.minY <= bounds.minY ? bounds.minY :
            rect.maxY >= bounds.maxY ? bounds.maxY - side : bounds.minY + fy * bounds.height - side / 2
        rect.size = CGSize(width: side, height: side)
        move(to: CGPoint(x: x, y: y))
    }

    mutating func drag(_ corner: Corner, to point: CGPoint) {
        let ax = corner.left ? rect.maxX : rect.minX
        let ay = corner.bottom ? rect.maxY : rect.minY
        let availableX = corner.left ? ax - bounds.minX : bounds.maxX - ax
        let availableY = corner.bottom ? ay - bounds.minY : bounds.maxY - ay
        let sx = corner.left ? ax - point.x : point.x - ax
        let sy = corner.bottom ? ay - point.y : point.y - ay
        let side = min(availableX, availableY, max(minimum, (sx + sy) * 0.5))
        rect = CGRect(x: corner.left ? ax - side : ax, y: corner.bottom ? ay - side : ay,
                      width: side, height: side)
    }
}
