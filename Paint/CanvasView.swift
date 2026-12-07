import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// Текстовое поле поверх холста для инструмента «Текст».
final class PaintTextView: NSTextView {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Холст: отрисовка изображения, масштаб, сетка, выделение и обработка мыши для всех инструментов.
final class CanvasView: NSView, NSTextViewDelegate {

    static let pad: CGFloat = 8
    static let handleSize: CGFloat = 7

    let doc: PaintDocument
    private var cancellables = Set<AnyCancellable>()

    // Кэш изображения
    private var cachedImage: NSImage?
    private var cachedVersion = -1
    private var imageDirty = true

    // Состояние операций
    private enum Handle { case right, bottom, corner }
    private var currentButton = 0
    private var dragStart: CGPoint?
    private var lastPoint: CGPoint?
    private var shapeRect: CGRect?
    private var previewPath: CGPath?
    private var freePoints: [CGPoint] = []
    private var polygonPoints: [CGPoint] = []
    private var polygonHover: CGPoint?
    private var curveEnds: (CGPoint, CGPoint)?
    private var curveC1: CGPoint?
    private var curveC2: CGPoint?
    private var curvePhase = 0
    private var selectionDragOffset: CGPoint?
    private var resizingHandle: Handle?
    private var resizePreview: CGSize?
    private var airbrushTimer: Timer?
    private var toolBeforePicker: PaintTool = .pencil
    private var textView: PaintTextView?
    private var textOrigin: CGPoint = .zero
    private var marchingPhase: CGFloat = 0
    private var marchTimer: Timer?

    init(doc: PaintDocument) {
        self.doc = doc
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        wantsLayer = true
        subscribe()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: - Подписки на документ

    private func subscribe() {
        let redraw: [AnyPublisher<Void, Never>] = [
            doc.$bitmapVersion.map { _ in () }.eraseToAnyPublisher(),
            doc.$bitmap.map { _ in () }.eraseToAnyPublisher(),
            doc.$zoom.map { _ in () }.eraseToAnyPublisher(),
            doc.$showGrid.map { _ in () }.eraseToAnyPublisher(),
            doc.$selection.map { _ in () }.eraseToAnyPublisher(),
            doc.$color1.map { _ in () }.eraseToAnyPublisher(),
            doc.$color2.map { _ in () }.eraseToAnyPublisher(),
            doc.$fontFamily.map { _ in () }.eraseToAnyPublisher(),
            doc.$fontSize.map { _ in () }.eraseToAnyPublisher(),
            doc.$textBold.map { _ in () }.eraseToAnyPublisher(),
            doc.$textItalic.map { _ in () }.eraseToAnyPublisher(),
            doc.$textUnderline.map { _ in () }.eraseToAnyPublisher(),
            doc.$textStrikethrough.map { _ in () }.eraseToAnyPublisher(),
            doc.$textOpaqueBackground.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(redraw)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncFromDocument() }
            .store(in: &cancellables)

        doc.$tool
            .sink { [weak self] newTool in
                guard let self = self else { return }
                if newTool != .picker { self.toolBeforePicker = newTool }
                if newTool != .shape { self.resetShapeState() }
                self.window?.invalidateCursorRects(for: self)
            }
            .store(in: &cancellables)

        doc.$commitRequestVersion
            .dropFirst()
            .sink { [weak self] _ in self?.commitPendingOperations() }
            .store(in: &cancellables)

        doc.$scrollRequest
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] point in
                guard let self = self else { return }
                self.updateFrameSize()
                self.scrollToCenter(canvasPoint: point)
                self.doc.scrollRequest = nil
            }
            .store(in: &cancellables)
    }

    private func syncFromDocument() {
        if doc.bitmapVersion != cachedVersion { imageDirty = true }
        updateFrameSize()
        applyTextStyleToEditor()
        updateMarchingAnts()
        needsDisplay = true
    }

    // MARK: - Геометрия

    var zoom: CGFloat { doc.zoom }

    var canvasRect: CGRect {
        CGRect(x: CanvasView.pad, y: CanvasView.pad,
               width: doc.canvasSize.width * zoom, height: doc.canvasSize.height * zoom)
    }

    func toCanvas(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - CanvasView.pad) / zoom, y: (p.y - CanvasView.pad) / zoom)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * zoom + CanvasView.pad, y: p.y * zoom + CanvasView.pad)
    }

    private func pixelPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: floor(p.x), y: floor(p.y))
    }

    func updateFrameSize() {
        let cr = canvasRect
        var w = cr.maxX + CanvasView.pad * 2 + CanvasView.handleSize
        var h = cr.maxY + CanvasView.pad * 2 + CanvasView.handleSize
        if let clip = enclosingScrollView?.contentView {
            w = max(w, clip.bounds.width)
            h = max(h, clip.bounds.height)
        }
        if frame.size.width != w || frame.size.height != h {
            setFrameSize(NSSize(width: w, height: h))
        }
        updateRulers()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let clip = superview as? NSClipView {
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipChanged), name: NSView.frameDidChangeNotification, object: clip)
        }
        updateFrameSize()
    }

    @objc private func clipChanged() {
        updateFrameSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingAreas()
        updateFrameSize()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        let ta = NSTrackingArea(rect: .zero,
                                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                owner: self, userInfo: nil)
        addTrackingArea(ta)
    }

    func scrollToCenter(canvasPoint: CGPoint) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let vp = toView(canvasPoint)
        var origin = CGPoint(x: vp.x - clip.bounds.width / 2, y: vp.y - clip.bounds.height / 2)
        origin.x = max(0, min(origin.x, frame.width - clip.bounds.width))
        origin.y = max(0, min(origin.y, frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // MARK: - Линейки

    private static var registeredUnits = Set<String>()

    func updateRulers() {
        guard let sv = enclosingScrollView else { return }
        let name = "px@\(zoom)"
        if !CanvasView.registeredUnits.contains(name) {
            NSRulerView.registerUnit(withName: NSRulerView.UnitName(name), abbreviation: "px",
                                     unitToPointsConversionFactor: zoom,
                                     stepUpCycle: [2], stepDownCycle: [0.5])
            CanvasView.registeredUnits.insert(name)
        }
        for ruler in [sv.horizontalRulerView, sv.verticalRulerView].compactMap({ $0 }) {
            ruler.clientView = self
            ruler.measurementUnits = NSRulerView.UnitName(name)
            ruler.originOffset = CanvasView.pad
            ruler.needsDisplay = true
        }
    }

    // MARK: - Курсор

    override func resetCursorRects() {
        let cursor: NSCursor
        switch doc.tool {
        case .text: cursor = .iBeam
        case .selectRect, .selectFree: cursor = .crosshair
        case .magnifier: cursor = .crosshair
        default: cursor = .crosshair
        }
        addCursorRect(canvasRect, cursor: cursor)
        for (r, h) in handleRects() {
            switch h {
            case .right: addCursorRect(r, cursor: .resizeLeftRight)
            case .bottom: addCursorRect(r, cursor: .resizeUpDown)
            case .corner: addCursorRect(r, cursor: .crosshair)
            }
        }
    }

    private func handleRects() -> [(CGRect, Handle)] {
        let cr = canvasRect
        let s = CanvasView.handleSize
        let gap: CGFloat = 3
        return [
            (CGRect(x: cr.maxX + gap, y: cr.midY - s / 2, width: s, height: s), .right),
            (CGRect(x: cr.midX - s / 2, y: cr.maxY + gap, width: s, height: s), .bottom),
            (CGRect(x: cr.maxX + gap, y: cr.maxY + gap, width: s, height: s), .corner)
        ]
    }

    // MARK: - Отрисовка

    private func currentImage() -> NSImage? {
        if imageDirty || cachedImage == nil {
            if let cg = doc.bitmap.cgImage {
                cachedImage = NSImage(cgImage: cg, size: doc.canvasSize)
            }
            cachedVersion = doc.bitmapVersion
            imageDirty = false
        }
        return cachedImage
    }

    private func invalidateImage() {
        imageDirty = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let gc = NSGraphicsContext.current else { return }
        let ctx = gc.cgContext

        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()

        let cr = canvasRect

        // Тень и подложка холста
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        NSColor.white.setFill()
        cr.fill()
        ctx.restoreGState()
        drawCheckerboard(in: cr, ctx: ctx)

        // Изображение
        if let img = currentImage() {
            gc.saveGraphicsState()
            gc.imageInterpolation = zoom >= 1 ? .none : .high
            img.draw(in: cr, from: NSRect(origin: .zero, size: doc.canvasSize), operation: .sourceOver, fraction: 1,
                     respectFlipped: true, hints: [.interpolation: NSNumber(value: zoom >= 1 ? NSImageInterpolation.none.rawValue : NSImageInterpolation.high.rawValue)])
            gc.restoreGraphicsState()
        }

        // Содержимое холста в его координатах: плавающее выделение, предпросмотр
        ctx.saveGState()
        ctx.clip(to: cr)
        ctx.translateBy(x: CanvasView.pad, y: CanvasView.pad)
        ctx.scaleBy(x: zoom, y: zoom)

        if let sel = doc.selection, let f = sel.floating {
            Bitmap.drawImage(f, in: sel.rect, context: ctx, interpolation: zoom >= 1 ? .none : .high)
        }
        drawPreview(in: ctx)
        ctx.restoreGState()

        // Сетка
        if doc.showGrid && zoom >= 2 { drawGrid(in: cr, ctx: ctx) }

        // Выделение
        if let sel = doc.selection { drawMarquee(for: sel, ctx: ctx) }
        if dragStart != nil, (doc.tool == .selectRect), let r = shapeRect {
            drawDashed(rectInView: viewRect(r), ctx: ctx)
        }
        if !freePoints.isEmpty && doc.tool == .selectFree {
            let p = CGMutablePath()
            p.addLines(between: freePoints.map(toView))
            drawDashed(path: p, ctx: ctx)
        }

        // Рамка вокруг текстового поля
        if let tv = textView {
            drawDashed(rectInView: tv.frame.insetBy(dx: -2, dy: -2), ctx: ctx)
        }

        // Предпросмотр изменения размера холста
        if let s = resizePreview {
            drawDashed(rectInView: CGRect(x: cr.minX, y: cr.minY, width: s.width * zoom, height: s.height * zoom), ctx: ctx)
        }

        // Маркеры изменения размера холста
        for (r, _) in handleRects() {
            NSColor.white.setFill(); r.fill()
            NSColor.darkGray.setStroke()
            let b = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); b.lineWidth = 1; b.stroke()
        }
    }

    private func drawCheckerboard(in rect: CGRect, ctx: CGContext) {
        // Шахматный фон виден только там, где изображение прозрачно.
        ctx.saveGState()
        ctx.clip(to: rect)
        NSColor(white: 0.9, alpha: 1).setFill()
        let s: CGFloat = 8
        var y = rect.minY
        var row = 0
        while y < rect.maxY {
            var x = rect.minX + (row % 2 == 0 ? 0 : s)
            while x < rect.maxX {
                ctx.fill(CGRect(x: x, y: y, width: s, height: s))
                x += s * 2
            }
            y += s
            row += 1
        }
        ctx.restoreGState()
    }

    private func drawGrid(in cr: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: cr)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(zoom >= 4 ? 0.25 : 0.15).cgColor)
        ctx.setLineWidth(1)
        var x = cr.minX
        while x <= cr.maxX {
            ctx.move(to: CGPoint(x: x + 0.5, y: cr.minY)); ctx.addLine(to: CGPoint(x: x + 0.5, y: cr.maxY))
            x += zoom
        }
        var y = cr.minY
        while y <= cr.maxY {
            ctx.move(to: CGPoint(x: cr.minX, y: y + 0.5)); ctx.addLine(to: CGPoint(x: cr.maxX, y: y + 0.5))
            y += zoom
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * zoom + CanvasView.pad, y: r.minY * zoom + CanvasView.pad, width: r.width * zoom, height: r.height * zoom)
    }

    private func drawMarquee(for sel: Selection, ctx: CGContext) {
        if let path = sel.absolutePath, !sel.isFloating {
            var t = CGAffineTransform(translationX: CanvasView.pad, y: CanvasView.pad).scaledBy(x: zoom, y: zoom)
            if let vp = path.copy(using: &t) { drawDashed(path: vp, ctx: ctx) }
        } else {
            drawDashed(rectInView: viewRect(sel.rect), ctx: ctx)
        }
    }

    private func drawDashed(rectInView r: CGRect, ctx: CGContext) {
        let p = CGMutablePath()
        p.addRect(r.insetBy(dx: -0.5, dy: -0.5))
        drawDashed(path: p, ctx: ctx)
    }

    private func drawDashed(path: CGPath, ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.strokePath()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineDash(phase: marchingPhase, lengths: [4, 4])
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func updateMarchingAnts() {
        let needed = doc.selection != nil
        if needed && marchTimer == nil {
            marchTimer = Timer.scheduledTimer(timeInterval: 0.12, target: self, selector: #selector(marchTick), userInfo: nil, repeats: true)
        } else if !needed, let t = marchTimer {
            t.invalidate()
            marchTimer = nil
        }
    }

    @objc private func marchTick() {
        marchingPhase = (marchingPhase + 1).truncatingRemainder(dividingBy: 8)
        if let sel = doc.selection {
            setNeedsDisplay(viewRect(sel.rect).insetBy(dx: -4, dy: -4))
        }
    }

    private func currentStyle() -> PaintStyle {
        let swap = currentButton == 1
        return PaintStyle(strokeColor: swap ? doc.color2 : doc.color1,
                          fillColor: swap ? doc.color1 : doc.color2,
                          lineWidth: doc.lineWidth,
                          stroke: doc.outline,
                          fill: doc.shapeFill)
    }

    /// Предпросмотр фигуры/кривой/многоугольника (в координатах холста).
    private func drawPreview(in ctx: CGContext) {
        guard doc.tool == .shape else { return }
        let style = currentStyle()
        switch doc.shape {
        case .curve:
            if let ends = curveEnds {
                let path = Renderer.curvePath(from: ends.0, to: ends.1, control1: curveC1, control2: curveC2)
                Renderer.drawPath(path, style: style, closed: false, in: ctx)
            } else if let s = dragStart, let e = lastPoint {
                Renderer.drawPath(Renderer.curvePath(from: s, to: e, control1: nil, control2: nil), style: style, closed: false, in: ctx)
            }
        case .polygon:
            var pts = polygonPoints
            if pts.isEmpty, let s = dragStart, let e = lastPoint { pts = [s, e] }
            else if let h = polygonHover { pts.append(h) }
            if pts.count >= 2 {
                Renderer.drawPath(Renderer.polygonPath(pts, closed: false), style: style, closed: false, in: ctx)
            }
        case .line:
            if let r = shapeRect {
                Renderer.drawPath(CanvasView.linePath(r), style: style, closed: false, in: ctx)
            }
        default:
            if let r = shapeRect {
                Renderer.drawShape(doc.shape, rect: r, style: style, in: ctx)
            }
        }
    }

    /// Линия из прямоугольника, где origin — начало, а size — направление (может быть отрицательным).
    static func linePath(_ r: CGRect) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.origin.x, y: r.origin.y))
        p.addLine(to: CGPoint(x: r.origin.x + r.size.width, y: r.origin.y + r.size.height))
        return p
    }

    // MARK: - Мышь

    override func mouseDown(with event: NSEvent) { handleDown(event, button: 0) }
    override func rightMouseDown(with event: NSEvent) { handleDown(event, button: 1) }
    override func mouseDragged(with event: NSEvent) { handleDrag(event) }
    override func rightMouseDragged(with event: NSEvent) { handleDrag(event) }
    override func mouseUp(with event: NSEvent) { handleUp(event) }
    override func rightMouseUp(with event: NSEvent) { handleUp(event) }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let cp = toCanvas(p)
        if doc.bitmap.bounds.contains(cp) {
            doc.cursorPosition = pixelPoint(cp)
        } else {
            doc.cursorPosition = nil
        }
        if doc.tool == .shape && doc.shape == .polygon && !polygonPoints.isEmpty {
            polygonHover = cp
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        doc.cursorPosition = nil
    }

    private func handleDown(_ event: NSEvent, button: Int) {
        window?.makeFirstResponder(self)
        currentButton = button
        let p = convert(event.locationInWindow, from: nil)
        let cp = toCanvas(p)
        let shift = event.modifierFlags.contains(.shift)

        // Маркеры изменения размера холста
        if button == 0, textView == nil {
            for (r, h) in handleRects() where r.insetBy(dx: -3, dy: -3).contains(p) {
                resizingHandle = h
                resizePreview = doc.canvasSize
                return
            }
        }

        // Активное текстовое поле: клик вне его — завершить ввод.
        if let tv = textView {
            if tv.frame.insetBy(dx: -4, dy: -4).contains(p) { return }
            commitText()
            if doc.tool != .text { return }
        }

        switch doc.tool {
        case .pencil, .brush, .eraser:
            guard doc.bitmap.bounds.insetBy(dx: -doc.lineWidth * 4, dy: -doc.lineWidth * 4).contains(cp) else { return }
            doc.pushUndo()
            lastPoint = cp
            dragStart = cp
            strokeSegment(from: cp, to: cp)
            if doc.tool == .brush && doc.brush == .airbrush {
                airbrushTimer = Timer.scheduledTimer(timeInterval: 0.05, target: self, selector: #selector(airbrushTick), userInfo: nil, repeats: true)
            }

        case .fill:
            let pp = pixelPoint(cp)
            guard doc.bitmap.bounds.contains(pp) else { return }
            doc.commitSelection()
            doc.pushUndo()
            doc.bitmap.floodFill(x: Int(pp.x), y: Int(pp.y), color: button == 0 ? doc.color1 : doc.color2)
            doc.markChanged()

        case .picker:
            let pp = pixelPoint(cp)
            if let c = doc.bitmap.pixelColor(x: Int(pp.x), y: Int(pp.y)) {
                doc.setColor(c, slot: button == 0 ? 1 : 2)
            }
            doc.tool = toolBeforePicker

        case .magnifier:
            if button == 0 { doc.zoomIn(at: cp) } else { doc.zoomOut(at: cp) }

        case .text:
            guard doc.bitmap.bounds.contains(cp) else { return }
            beginText(at: pixelPoint(cp), viewPoint: p)

        case .shape:
            handleShapeDown(cp, clickCount: event.clickCount, shift: shift)

        case .selectRect, .selectFree:
            if let sel = doc.selection, sel.rect.contains(cp), hitSelection(sel, at: cp) {
                if doc.liftSelection(), let s = doc.selection {
                    selectionDragOffset = CGPoint(x: cp.x - s.rect.minX, y: cp.y - s.rect.minY)
                }
                return
            }
            doc.commitSelection()
            dragStart = cp
            lastPoint = cp
            if doc.tool == .selectRect {
                shapeRect = nil
            } else {
                freePoints = [cp]
            }
        }
        needsDisplay = true
    }

    private func hitSelection(_ sel: Selection, at cp: CGPoint) -> Bool {
        if let path = sel.absolutePath, !sel.isFloating { return path.contains(cp) }
        return sel.rect.contains(cp)
    }

    private func handleDrag(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let cp = toCanvas(p)
        let shift = event.modifierFlags.contains(.shift)
        if doc.bitmap.bounds.contains(cp) { doc.cursorPosition = pixelPoint(cp) }

        if let h = resizingHandle {
            var s = doc.canvasSize
            if h == .right || h == .corner { s.width = max(1, cp.x.rounded()) }
            if h == .bottom || h == .corner { s.height = max(1, cp.y.rounded()) }
            resizePreview = s
            doc.dragSize = s
            needsDisplay = true
            return
        }

        if let off = selectionDragOffset, var sel = doc.selection {
            sel.rect.origin = CGPoint(x: (cp.x - off.x).rounded(), y: (cp.y - off.y).rounded())
            doc.selection = sel
            return
        }

        switch doc.tool {
        case .pencil, .brush, .eraser:
            guard let last = lastPoint else { return }
            strokeSegment(from: last, to: cp)
            lastPoint = cp

        case .shape:
            handleShapeDrag(cp, shift: shift)

        case .selectRect:
            guard let s = dragStart else { return }
            let r = rect(from: s, to: cp, shift: shift)
            shapeRect = r
            doc.dragSize = r.size
            needsDisplay = true

        case .selectFree:
            guard dragStart != nil else { return }
            freePoints.append(cp)
            needsDisplay = true

        default:
            break
        }
    }

    private func handleUp(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let cp = toCanvas(p)
        let shift = event.modifierFlags.contains(.shift)
        airbrushTimer?.invalidate()
        airbrushTimer = nil
        doc.dragSize = nil

        if resizingHandle != nil {
            resizingHandle = nil
            if let s = resizePreview {
                doc.resizeCanvas(width: Int(s.width), height: Int(s.height))
            }
            resizePreview = nil
            needsDisplay = true
            return
        }

        if selectionDragOffset != nil {
            selectionDragOffset = nil
            return
        }

        switch doc.tool {
        case .pencil, .brush, .eraser:
            if lastPoint != nil {
                doc.markChanged()
            }
            lastPoint = nil
            dragStart = nil

        case .shape:
            handleShapeUp(cp, shift: shift)

        case .selectRect:
            if let s = dragStart {
                let r = rect(from: s, to: cp, shift: shift).integral.intersection(doc.bitmap.bounds)
                doc.selection = (r.width >= 1 && r.height >= 1) ? Selection(rect: r, freePath: nil, floating: nil) : nil
            }
            dragStart = nil
            shapeRect = nil
            needsDisplay = true

        case .selectFree:
            if freePoints.count >= 3 {
                let path = CGMutablePath()
                path.addLines(between: freePoints)
                path.closeSubpath()
                let box = path.boundingBoxOfPath.integral.intersection(doc.bitmap.bounds)
                if box.width >= 1 && box.height >= 1 {
                    var t = CGAffineTransform(translationX: -box.minX, y: -box.minY)
                    doc.selection = Selection(rect: box, freePath: path.copy(using: &t), floating: nil)
                }
            }
            freePoints = []
            dragStart = nil
            needsDisplay = true

        default:
            break
        }
    }

    private func rect(from a: CGPoint, to b: CGPoint, shift: Bool) -> CGRect {
        var dx = b.x - a.x, dy = b.y - a.y
        if shift {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        return CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
    }

    private func snappedLineEnd(from a: CGPoint, to b: CGPoint, shift: Bool) -> CGPoint {
        guard shift else { return b }
        let dx = b.x - a.x, dy = b.y - a.y
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4
        let snapped = (angle / step).rounded() * step
        let len = hypot(dx, dy)
        return CGPoint(x: a.x + cos(snapped) * len, y: a.y + sin(snapped) * len)
    }

    // MARK: Штрихи

    private func strokeSegment(from a: CGPoint, to b: CGPoint) {
        let ctx = doc.bitmap.context
        let color = currentButton == 0 ? doc.color1 : doc.color2
        switch doc.tool {
        case .pencil:
            Renderer.pencilSegment(from: pixelPoint(a), to: pixelPoint(b), color: color, width: doc.lineWidth, in: ctx)
        case .eraser:
            Renderer.eraserSegment(from: a, to: b, color: currentButton == 0 ? doc.color2 : doc.color1, size: doc.lineWidth, in: ctx)
        case .brush:
            Renderer.brushSegment(doc.brush, from: a, to: b, color: color, width: doc.lineWidth, in: ctx)
        default:
            return
        }
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            .insetBy(dx: -doc.lineWidth * 5 - 2, dy: -doc.lineWidth * 5 - 2)
        imageDirty = true
        setNeedsDisplay(viewRect(r))
    }

    @objc private func airbrushTick() {
        guard let p = lastPoint else { return }
        strokeSegment(from: p, to: p)
    }

    // MARK: Фигуры

    private func resetShapeState() {
        dragStart = nil
        lastPoint = nil
        shapeRect = nil
        polygonPoints = []
        polygonHover = nil
        curveEnds = nil
        curveC1 = nil
        curveC2 = nil
        curvePhase = 0
        needsDisplay = true
    }

    private func handleShapeDown(_ cp: CGPoint, clickCount: Int, shift: Bool) {
        switch doc.shape {
        case .curve:
            if curvePhase == 0 {
                dragStart = cp
                lastPoint = cp
            } else if curvePhase == 1 {
                curveC1 = cp
            } else {
                curveC2 = cp
            }
        case .polygon:
            if polygonPoints.isEmpty {
                dragStart = cp
                lastPoint = cp
            } else {
                if clickCount >= 2 || (hypot(cp.x - polygonPoints[0].x, cp.y - polygonPoints[0].y) * zoom < 6) {
                    commitPolygon()
                } else {
                    polygonPoints.append(cp)
                    polygonHover = cp
                }
            }
        default:
            dragStart = cp
            lastPoint = cp
            shapeRect = CGRect(origin: cp, size: .zero)
        }
        needsDisplay = true
    }

    private func handleShapeDrag(_ cp: CGPoint, shift: Bool) {
        switch doc.shape {
        case .curve:
            if curvePhase == 0, let s = dragStart {
                lastPoint = snappedLineEnd(from: s, to: cp, shift: shift)
            } else if curvePhase == 1 {
                curveC1 = cp
            } else {
                curveC2 = cp
            }
        case .polygon:
            if polygonPoints.isEmpty, let s = dragStart {
                lastPoint = snappedLineEnd(from: s, to: cp, shift: shift)
            } else {
                polygonHover = cp
            }
        case .line:
            guard let s = dragStart else { return }
            let e = snappedLineEnd(from: s, to: cp, shift: shift)
            shapeRect = CGRect(x: s.x, y: s.y, width: e.x - s.x, height: e.y - s.y)
            doc.dragSize = CGSize(width: abs(e.x - s.x), height: abs(e.y - s.y))
        default:
            guard let s = dragStart else { return }
            shapeRect = rect(from: s, to: cp, shift: shift)
            doc.dragSize = shapeRect?.size
        }
        needsDisplay = true
    }

    private func handleShapeUp(_ cp: CGPoint, shift: Bool) {
        switch doc.shape {
        case .curve:
            if curvePhase == 0, let s = dragStart, let e = lastPoint {
                if hypot(e.x - s.x, e.y - s.y) >= 1 {
                    curveEnds = (s, e)
                    curvePhase = 1
                }
                dragStart = nil
                lastPoint = nil
            } else if curvePhase == 1 {
                curvePhase = 2
            } else if curvePhase == 2 {
                commitCurve()
            }
        case .polygon:
            if polygonPoints.isEmpty, let s = dragStart, let e = lastPoint {
                if hypot(e.x - s.x, e.y - s.y) >= 1 {
                    polygonPoints = [s, e]
                    polygonHover = e
                }
                dragStart = nil
                lastPoint = nil
            }
        default:
            if let r = shapeRect {
                // Для линии прямоугольник хранит направление: size может быть отрицательным.
                if abs(r.size.width) >= 1 || abs(r.size.height) >= 1 {
                    doc.commitSelection()
                    doc.pushUndo()
                    if doc.shape == .line {
                        Renderer.drawPath(CanvasView.linePath(r), style: currentStyle(), closed: false, in: doc.bitmap.context)
                    } else {
                        Renderer.drawShape(doc.shape, rect: r, style: currentStyle(), in: doc.bitmap.context)
                    }
                    doc.markChanged()
                }
            }
            shapeRect = nil
            dragStart = nil
            lastPoint = nil
        }
        needsDisplay = true
    }

    private func commitCurve() {
        if let ends = curveEnds {
            doc.commitSelection()
            doc.pushUndo()
            let path = Renderer.curvePath(from: ends.0, to: ends.1, control1: curveC1, control2: curveC2)
            Renderer.drawPath(path, style: currentStyle(), closed: false, in: doc.bitmap.context)
            doc.markChanged()
        }
        resetShapeState()
    }

    private func commitPolygon() {
        if polygonPoints.count >= 2 {
            doc.commitSelection()
            doc.pushUndo()
            let path = Renderer.polygonPath(polygonPoints, closed: polygonPoints.count >= 3)
            Renderer.drawPath(path, style: currentStyle(), closed: polygonPoints.count >= 3, in: doc.bitmap.context)
            doc.markChanged()
        }
        resetShapeState()
    }

    /// Завершает всё, что «висит» на холсте: текст, кривую, многоугольник.
    func commitPendingOperations() {
        if textView != nil { commitText() }
        if curvePhase > 0 { commitCurve() }
        if !polygonPoints.isEmpty { commitPolygon() }
    }

    // MARK: Текст

    private func scaledFont() -> NSFont {
        let f = doc.currentFont
        return NSFont(descriptor: f.fontDescriptor, size: f.pointSize * zoom) ?? f
    }

    private func beginText(at canvasPoint: CGPoint, viewPoint: CGPoint) {
        doc.commitSelection()
        textOrigin = canvasPoint
        let origin = toView(canvasPoint)
        let tv = PaintTextView(frame: NSRect(x: origin.x, y: origin.y, width: 40 * zoom, height: doc.fontSize * zoom * 1.5))
        tv.delegate = self
        tv.isRichText = false
        tv.isFieldEditor = false
        tv.allowsUndo = true
        tv.minSize = NSSize(width: 20, height: 10)
        tv.maxSize = NSSize(width: 100_000, height: 100_000)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        tv.textContainerInset = NSSize(width: 2, height: 2)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.onCancel = { [weak self] in self?.commitText() }
        addSubview(tv)
        textView = tv
        applyTextStyleToEditor()
        window?.makeFirstResponder(tv)
        doc.isEditingText = true
        needsDisplay = true
    }

    private func applyTextStyleToEditor() {
        guard let tv = textView else { return }
        let font = scaledFont()
        tv.font = font
        tv.textColor = doc.color1
        tv.drawsBackground = doc.textOpaqueBackground
        tv.backgroundColor = doc.textOpaqueBackground ? doc.color2 : .clear
        tv.insertionPointColor = doc.color1
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: doc.color1]
        if doc.textUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if doc.textStrikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        tv.typingAttributes = attrs
        if let storage = tv.textStorage, storage.length > 0 {
            storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }
        tv.sizeToFit()
    }

    func textDidChange(_ notification: Notification) {
        textView?.sizeToFit()
        needsDisplay = true
    }

    func commitText() {
        guard let tv = textView else { return }
        let text = tv.string
        let frameInView = tv.frame
        tv.removeFromSuperview()
        textView = nil
        doc.isEditingText = false
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.pushUndo()
            let attributed = NSAttributedString(string: text, attributes: doc.textAttributes)
            let rect = CGRect(x: textOrigin.x + 2, y: textOrigin.y + 2,
                              width: frameInView.width / zoom + 4, height: frameInView.height / zoom + 4)
            let bgRect = CGRect(x: textOrigin.x, y: textOrigin.y, width: frameInView.width / zoom, height: frameInView.height / zoom)
            if doc.textOpaqueBackground {
                doc.bitmap.fill(rect: bgRect, color: doc.color2)
            }
            Renderer.drawText(attributed, in: rect, background: nil, context: doc.bitmap.context)
            doc.markChanged()
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: - Клавиатура

    override func keyDown(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        let step: CGFloat = shift ? 10 : 1
        switch event.keyCode {
        case 51, 117: // Backspace / Delete
            if doc.selection != nil { doc.deleteSelection() } else { super.keyDown(with: event) }
        case 53: // Escape
            if curvePhase > 0 || !polygonPoints.isEmpty { resetShapeState() }
            else if doc.selection != nil { doc.commitSelection() }
            else { super.keyDown(with: event) }
        case 123: moveSelectionOrSuper(dx: -step, dy: 0, event: event)
        case 124: moveSelectionOrSuper(dx: step, dy: 0, event: event)
        case 125: moveSelectionOrSuper(dx: 0, dy: step, event: event)
        case 126: moveSelectionOrSuper(dx: 0, dy: -step, event: event)
        case 36, 76: // Enter — завершить многоугольник/кривую
            if !polygonPoints.isEmpty { commitPolygon() }
            else if curvePhase > 0 { commitCurve() }
            else { super.keyDown(with: event) }
        default:
            super.keyDown(with: event)
        }
    }

    private func moveSelectionOrSuper(dx: CGFloat, dy: CGFloat, event: NSEvent) {
        if doc.selection != nil {
            doc.moveSelection(by: CGSize(width: dx, height: dy))
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Жесты

    private var magnifyAccumulator: CGFloat = 0

    override func magnify(with event: NSEvent) {
        magnifyAccumulator += event.magnification
        let p = toCanvas(convert(event.locationInWindow, from: nil))
        if magnifyAccumulator > 0.25 {
            magnifyAccumulator = 0
            doc.zoomIn(at: p)
        } else if magnifyAccumulator < -0.25 {
            magnifyAccumulator = 0
            doc.zoomOut(at: p)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let p = toCanvas(convert(event.locationInWindow, from: nil))
            if event.scrollingDeltaY > 0 { doc.zoomIn(at: p) } else if event.scrollingDeltaY < 0 { doc.zoomOut(at: p) }
            return
        }
        super.scrollWheel(with: event)
    }
}

// MARK: - SwiftUI-обёртка

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var doc: PaintDocument

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.drawsBackground = true
        sv.backgroundColor = .underPageBackgroundColor
        sv.hasHorizontalRuler = true
        sv.hasVerticalRuler = true
        sv.allowsMagnification = false
        let canvas = CanvasView(doc: doc)
        sv.documentView = canvas
        sv.rulersVisible = doc.showRulers
        canvas.updateRulers()
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        if sv.rulersVisible != doc.showRulers {
            sv.rulersVisible = doc.showRulers
            (sv.documentView as? CanvasView)?.updateRulers()
        }
    }
}
