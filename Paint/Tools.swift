import Foundation
import AppKit
import CoreGraphics

// MARK: - Инструменты

enum PaintTool: String, CaseIterable, Identifiable {
    case pencil, fill, text, eraser, picker, magnifier, brush, shape, selectRect, selectFree
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pencil: return "Карандаш"
        case .fill: return "Заливка цветом"
        case .text: return "Текст"
        case .eraser: return "Ластик"
        case .picker: return "Палитра (пипетка)"
        case .magnifier: return "Масштаб"
        case .brush: return "Кисти"
        case .shape: return "Фигуры"
        case .selectRect: return "Прямоугольная область"
        case .selectFree: return "Произвольная область"
        }
    }

    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .fill: return "drop.fill"
        case .text: return "textformat"
        case .eraser: return "eraser.fill"
        case .picker: return "eyedropper"
        case .magnifier: return "magnifyingglass"
        case .brush: return "paintbrush.pointed.fill"
        case .shape: return "square.on.circle"
        case .selectRect: return "rectangle.dashed"
        case .selectFree: return "lasso"
        }
    }

    /// Доступные толщины линии для инструмента (как в Paint).
    var lineWidths: [CGFloat] {
        switch self {
        case .pencil: return [1, 2, 3, 4]
        case .eraser: return [4, 6, 8, 10]
        case .brush: return [1, 3, 5, 8]
        case .shape: return [1, 3, 5, 8]
        default: return [1, 3, 5, 8]
        }
    }
}

enum BrushKind: String, CaseIterable, Identifiable {
    case brush, calligraphy1, calligraphy2, airbrush, oil, crayon, marker, naturalPencil, watercolor
    var id: String { rawValue }

    var title: String {
        switch self {
        case .brush: return "Кисть"
        case .calligraphy1: return "Каллиграфическая кисть 1"
        case .calligraphy2: return "Каллиграфическая кисть 2"
        case .airbrush: return "Распылитель"
        case .oil: return "Кисть для масляных красок"
        case .crayon: return "Пастель"
        case .marker: return "Маркер"
        case .naturalPencil: return "Обычный карандаш"
        case .watercolor: return "Акварельная кисть"
        }
    }

    var symbol: String {
        switch self {
        case .brush: return "paintbrush.pointed.fill"
        case .calligraphy1: return "pencil.tip"
        case .calligraphy2: return "pencil.tip.crop.left"
        case .airbrush: return "sparkles"
        case .oil: return "paintbrush.fill"
        case .crayon: return "scribble"
        case .marker: return "highlighter"
        case .naturalPencil: return "pencil.line"
        case .watercolor: return "drop.halffull"
        }
    }
}

enum OutlineStyle: String, CaseIterable, Identifiable {
    case none, solid
    var id: String { rawValue }
    var title: String { self == .none ? "Без контура" : "Сплошной цвет" }
}

enum ShapeFill: String, CaseIterable, Identifiable {
    case none, solid
    var id: String { rawValue }
    var title: String { self == .none ? "Без заливки" : "Сплошной цвет" }
}

// MARK: - Фигуры

enum ShapeKind: String, CaseIterable, Identifiable {
    case line, curve, oval, rectangle, roundedRect, polygon, triangle, rightTriangle, diamond,
         pentagon, hexagon, arrowRight, arrowLeft, arrowUp, arrowDown, star4, star5, star6,
         calloutRect, calloutOval, calloutCloud
    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return "Линия"
        case .curve: return "Кривая"
        case .oval: return "Овал"
        case .rectangle: return "Прямоугольник"
        case .roundedRect: return "Скруглённый прямоугольник"
        case .polygon: return "Многоугольник"
        case .triangle: return "Треугольник"
        case .rightTriangle: return "Прямоугольный треугольник"
        case .diamond: return "Ромб"
        case .pentagon: return "Пятиугольник"
        case .hexagon: return "Шестиугольник"
        case .arrowRight: return "Стрелка вправо"
        case .arrowLeft: return "Стрелка влево"
        case .arrowUp: return "Стрелка вверх"
        case .arrowDown: return "Стрелка вниз"
        case .star4: return "Четырёхконечная звезда"
        case .star5: return "Пятиконечная звезда"
        case .star6: return "Шестиконечная звезда"
        case .calloutRect: return "Прямоугольная выноска"
        case .calloutOval: return "Овальная выноска"
        case .calloutCloud: return "Выноска-облако"
        }
    }

    /// Фигуры, которые нельзя заливать (только линия).
    var isOpenPath: Bool { self == .line || self == .curve }

    /// Контур фигуры в заданном прямоугольнике.
    func path(in rect: CGRect) -> CGPath {
        let p = CGMutablePath()
        let r = rect
        let cx = r.midX, cy = r.midY
        func pt(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + r.width * fx, y: r.minY + r.height * fy)
        }
        func poly(_ pts: [CGPoint]) {
            guard let f = pts.first else { return }
            p.move(to: f)
            for q in pts.dropFirst() { p.addLine(to: q) }
            p.closeSubpath()
        }
        func star(points n: Int, inner: CGFloat) {
            var pts: [CGPoint] = []
            let rx = r.width / 2, ry = r.height / 2
            for i in 0..<(n * 2) {
                let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(n)
                let k: CGFloat = i % 2 == 0 ? 1 : inner
                pts.append(CGPoint(x: cx + rx * k * cos(a), y: cy + ry * k * sin(a)))
            }
            poly(pts)
        }
        func regular(_ n: Int) {
            var pts: [CGPoint] = []
            let rx = r.width / 2, ry = r.height / 2
            for i in 0..<n {
                let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(n)
                pts.append(CGPoint(x: cx + rx * cos(a), y: cy + ry * sin(a)))
            }
            poly(pts)
        }

        switch self {
        case .line, .curve, .polygon:
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        case .oval:
            p.addEllipse(in: r)
        case .rectangle:
            p.addRect(r)
        case .roundedRect:
            let rad = min(r.width, r.height) * 0.2
            p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
        case .triangle:
            poly([pt(0.5, 0), pt(1, 1), pt(0, 1)])
        case .rightTriangle:
            poly([pt(0, 0), pt(1, 1), pt(0, 1)])
        case .diamond:
            poly([pt(0.5, 0), pt(1, 0.5), pt(0.5, 1), pt(0, 0.5)])
        case .pentagon:
            poly([pt(0.5, 0), pt(1, 0.38), pt(0.81, 1), pt(0.19, 1), pt(0, 0.38)])
        case .hexagon:
            regular(6)
        case .arrowRight:
            poly([pt(0, 0.25), pt(0.6, 0.25), pt(0.6, 0), pt(1, 0.5), pt(0.6, 1), pt(0.6, 0.75), pt(0, 0.75)])
        case .arrowLeft:
            poly([pt(1, 0.25), pt(0.4, 0.25), pt(0.4, 0), pt(0, 0.5), pt(0.4, 1), pt(0.4, 0.75), pt(1, 0.75)])
        case .arrowUp:
            poly([pt(0.25, 1), pt(0.25, 0.4), pt(0, 0.4), pt(0.5, 0), pt(1, 0.4), pt(0.75, 0.4), pt(0.75, 1)])
        case .arrowDown:
            poly([pt(0.25, 0), pt(0.25, 0.6), pt(0, 0.6), pt(0.5, 1), pt(1, 0.6), pt(0.75, 0.6), pt(0.75, 0)])
        case .star4:
            star(points: 4, inner: 0.38)
        case .star5:
            star(points: 5, inner: 0.45)
        case .star6:
            star(points: 6, inner: 0.55)
        case .calloutRect:
            poly([pt(0, 0), pt(1, 0), pt(1, 0.7), pt(0.45, 0.7), pt(0.2, 1), pt(0.25, 0.7), pt(0, 0.7)])
        case .calloutOval:
            let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.75)
            p.addEllipse(in: body)
            p.move(to: pt(0.3, 0.68))
            p.addLine(to: pt(0.2, 1))
            p.addLine(to: pt(0.45, 0.74))
            p.closeSubpath()
        case .calloutCloud:
            // Облако из нескольких дуг + «хвост» из кружков.
            let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.72)
            let bumps: [(CGFloat, CGFloat, CGFloat)] = [
                (0.25, 0.3, 0.26), (0.5, 0.2, 0.3), (0.75, 0.3, 0.26),
                (0.85, 0.6, 0.22), (0.6, 0.75, 0.28), (0.35, 0.75, 0.26), (0.15, 0.58, 0.22)
            ]
            for (fx, fy, fr) in bumps {
                let rad = min(body.width, body.height) * fr
                p.addEllipse(in: CGRect(x: body.minX + body.width * fx - rad, y: body.minY + body.height * fy - rad,
                                        width: rad * 2, height: rad * 2))
            }
            let d1 = min(r.width, r.height) * 0.08
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.25 - d1, y: r.minY + r.height * 0.82 - d1, width: d1 * 2, height: d1 * 2))
            let d2 = d1 * 0.6
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.15 - d2, y: r.minY + r.height * 0.93 - d2, width: d2 * 2, height: d2 * 2))
        }
        return p
    }
}

// MARK: - Отрисовка

struct PaintStyle {
    var strokeColor: NSColor
    var fillColor: NSColor
    var lineWidth: CGFloat
    var stroke: OutlineStyle
    var fill: ShapeFill
}

enum Renderer {
    /// Рисует фигуру в контексте (используется и для холста, и для предпросмотра).
    static func drawShape(_ kind: ShapeKind, rect: CGRect, style: PaintStyle, in ctx: CGContext) {
        drawPath(kind.path(in: rect), style: style, closed: !kind.isOpenPath, in: ctx)
    }

    static func drawPath(_ path: CGPath, style: PaintStyle, closed: Bool, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        if closed && style.fill == .solid {
            ctx.addPath(path)
            ctx.setFillColor(style.fillColor.cgColorSRGB)
            ctx.fillPath(using: .evenOdd)
        }
        if style.stroke == .solid {
            ctx.addPath(path)
            ctx.setStrokeColor(style.strokeColor.cgColorSRGB)
            ctx.setLineWidth(style.lineWidth)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    static func curvePath(from a: CGPoint, to b: CGPoint, control1: CGPoint?, control2: CGPoint?) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        switch (control1, control2) {
        case (nil, _):
            p.addLine(to: b)
        case (let c1?, nil):
            p.addQuadCurve(to: b, control: c1)
        case (let c1?, let c2?):
            p.addCurve(to: b, control1: c1, control2: c2)
        }
        return p
    }

    static func polygonPath(_ points: [CGPoint], closed: Bool) -> CGPath {
        let p = CGMutablePath()
        guard let f = points.first else { return p }
        p.move(to: f)
        for q in points.dropFirst() { p.addLine(to: q) }
        if closed { p.closeSubpath() }
        return p
    }

    /// Отрезок карандаша (без сглаживания, как в Paint).
    static func pencilSegment(from a: CGPoint, to b: CGPoint, color: NSColor, width: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setStrokeColor(color.cgColorSRGB)
        ctx.setLineWidth(width)
        ctx.setLineCap(.square)
        ctx.move(to: CGPoint(x: a.x + 0.5, y: a.y + 0.5))
        ctx.addLine(to: CGPoint(x: b.x + 0.5, y: b.y + 0.5))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Ластик — квадрат цвета фона.
    static func eraserSegment(from a: CGPoint, to b: CGPoint, color: NSColor, size: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setFillColor(color.cgColorSRGB)
        let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y)))
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = a.x + (b.x - a.x) * t
            let y = a.y + (b.y - a.y) * t
            ctx.fill(CGRect(x: (x - size / 2).rounded(), y: (y - size / 2).rounded(), width: size, height: size))
        }
        ctx.restoreGState()
    }

    /// Мазок кисти выбранного вида.
    static func brushSegment(_ kind: BrushKind, from a: CGPoint, to b: CGPoint, color: NSColor, width: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let c = color.srgb
        switch kind {
        case .brush:
            ctx.setStrokeColor(c.cgColor)
            ctx.setLineWidth(width * 1.5)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()

        case .calligraphy1, .calligraphy2:
            // Плоское перо под углом 45°.
            let w = width * 2.2
            let angle: CGFloat = kind == .calligraphy1 ? -.pi / 4 : .pi / 4
            let dx = cos(angle) * w / 2, dy = sin(angle) * w / 2
            ctx.setFillColor(c.cgColor)
            ctx.move(to: CGPoint(x: a.x - dx, y: a.y - dy))
            ctx.addLine(to: CGPoint(x: a.x + dx, y: a.y + dy))
            ctx.addLine(to: CGPoint(x: b.x + dx, y: b.y + dy))
            ctx.addLine(to: CGPoint(x: b.x - dx, y: b.y - dy))
            ctx.closePath()
            ctx.fillPath()

        case .airbrush:
            // Случайные точки в радиусе.
            let radius = width * 4
            ctx.setFillColor(c.cgColor)
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 2))
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t
                for _ in 0..<Int(radius * 1.5) {
                    let ang = CGFloat.random(in: 0..<(2 * .pi))
                    let rr = sqrt(CGFloat.random(in: 0...1)) * radius
                    ctx.fill(CGRect(x: cx + cos(ang) * rr, y: cy + sin(ang) * rr, width: 1, height: 1))
                }
            }

        case .oil:
            let w = width * 2.5
            for i in 0..<5 {
                let off = (CGFloat(i) - 2) * w / 5
                let alpha: CGFloat = i == 2 ? 1 : 0.55
                ctx.setStrokeColor(c.withAlphaComponent(alpha).cgColor)
                ctx.setLineWidth(w / 3)
                ctx.move(to: CGPoint(x: a.x + off, y: a.y - off))
                ctx.addLine(to: CGPoint(x: b.x + off, y: b.y - off))
                ctx.strokePath()
            }

        case .crayon:
            // Зернистая пастель.
            let w = width * 2.5
            ctx.setFillColor(c.cgColor)
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y)))
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t
                for _ in 0..<Int(w * 2) {
                    let ox = CGFloat.random(in: -w / 2...w / 2), oy = CGFloat.random(in: -w / 2...w / 2)
                    if ox * ox + oy * oy <= w * w / 4 && Bool.random() {
                        ctx.fill(CGRect(x: cx + ox, y: cy + oy, width: 1, height: 1))
                    }
                }
            }

        case .marker:
            ctx.setBlendMode(.multiply)
            ctx.setLineCap(.square)
            ctx.setStrokeColor(c.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(width * 3)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()

        case .naturalPencil:
            ctx.setStrokeColor(c.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(max(1, width * 0.6))
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            ctx.setStrokeColor(c.withAlphaComponent(0.25).cgColor)
            ctx.setLineWidth(max(1, width * 0.6))
            ctx.move(to: CGPoint(x: a.x + 1, y: a.y + 1)); ctx.addLine(to: CGPoint(x: b.x + 1, y: b.y + 1)); ctx.strokePath()

        case .watercolor:
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(c.withAlphaComponent(0.12).cgColor)
            ctx.setLineWidth(width * 4)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            ctx.setStrokeColor(c.withAlphaComponent(0.12).cgColor)
            ctx.setLineWidth(width * 2.5)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Рисует текст в холст (контекст с началом координат в левом верхнем углу).
    static func drawText(_ text: NSAttributedString, in rect: CGRect, background: NSColor?, context ctx: CGContext) {
        ctx.saveGState()
        if let bg = background {
            ctx.setFillColor(bg.cgColorSRGB)
            ctx.fill(rect)
        }
        let gc = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}
