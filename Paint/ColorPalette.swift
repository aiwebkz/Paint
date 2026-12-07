import Foundation
import AppKit
import SwiftUI

/// Квадратик цвета, различающий левую и правую кнопку мыши (как палитра Paint).
struct ColorSwatch: NSViewRepresentable {
    var color: NSColor?
    var size: CGFloat = 20
    var isSelected = false
    var onLeftClick: () -> Void
    var onRightClick: () -> Void

    func makeNSView(context: Context) -> SwatchNSView {
        let v = SwatchNSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.onLeft = onLeftClick
        v.onRight = onRightClick
        v.color = color
        v.isSelected = isSelected
        v.toolTip = color?.hexString
        return v
    }

    func updateNSView(_ v: SwatchNSView, context: Context) {
        v.color = color
        v.isSelected = isSelected
        v.onLeft = onLeftClick
        v.onRight = onRightClick
        v.toolTip = color?.hexString
        v.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SwatchNSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class SwatchNSView: NSView {
    var color: NSColor? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }
    var onLeft: (() -> Void)?
    var onRight: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        if let c = color {
            c.setFill()
            path.fill()
        } else {
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            // Пустая ячейка пользовательского цвета
            NSColor.separatorColor.setStroke()
            let d = NSBezierPath()
            d.move(to: NSPoint(x: r.minX + 3, y: r.minY + 3))
            d.line(to: NSPoint(x: r.maxX - 3, y: r.maxY - 3))
            d.lineWidth = 1
            d.stroke()
        }
        if isSelected {
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
        } else {
            NSColor.black.withAlphaComponent(0.25).setStroke()
            path.lineWidth = 1
        }
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { onRight?() } else { onLeft?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRight?()
    }
}
