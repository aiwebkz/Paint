import Foundation
import AppKit
import CoreGraphics

/// Растровый холст. Система координат: начало в левом верхнем углу (как в Paint),
/// ось Y направлена вниз. Формат пикселей: RGBA, 8 бит на канал, premultiplied.
final class Bitmap {
    let width: Int
    let height: Int
    let context: CGContext

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    init(width: Int, height: Int, fill: NSColor? = .white) {
        self.width = max(1, width)
        self.height = max(1, height)
        let ctx = CGContext(
            data: nil,
            width: self.width,
            height: self.height,
            bitsPerComponent: 8,
            bytesPerRow: self.width * 4,
            space: Bitmap.colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Переворачиваем систему координат: (0,0) — левый верхний угол.
        ctx.translateBy(x: 0, y: CGFloat(self.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.clear(CGRect(x: 0, y: 0, width: self.width, height: self.height))
        if let fill = fill {
            ctx.setFillColor(fill.cgColorSRGB)
            ctx.fill(CGRect(x: 0, y: 0, width: self.width, height: self.height))
        }
        context = ctx
    }

    convenience init(image: CGImage) {
        self.init(width: image.width, height: image.height, fill: nil)
        draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    var size: CGSize { CGSize(width: width, height: height) }
    var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    var cgImage: CGImage? { context.makeImage() }

    /// Рисует CGImage в перевёрнутой системе координат (верхний левый угол) без искажений.
    func draw(_ image: CGImage, in rect: CGRect, interpolation: CGInterpolationQuality = .none) {
        Bitmap.drawImage(image, in: rect, context: context, interpolation: interpolation)
    }

    static func drawImage(_ image: CGImage, in rect: CGRect, context ctx: CGContext, interpolation: CGInterpolationQuality = .none) {
        ctx.saveGState()
        ctx.interpolationQuality = interpolation
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    func copy() -> Bitmap {
        let b = Bitmap(width: width, height: height, fill: nil)
        if let img = cgImage { b.draw(img, in: bounds) }
        return b
    }

    // MARK: - Пиксели

    var bytesPerRow: Int { context.bytesPerRow }

    var data: UnsafeMutablePointer<UInt8>? {
        context.data?.assumingMemoryBound(to: UInt8.self)
    }

    func pixelColor(x: Int, y: Int) -> NSColor? {
        guard x >= 0, y >= 0, x < width, y < height, let p = data else { return nil }
        let i = y * bytesPerRow + x * 4
        let a = CGFloat(p[i + 3]) / 255
        if a == 0 { return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0) }
        // premultiplied → straight
        return NSColor(srgbRed: CGFloat(p[i]) / 255 / a,
                       green: CGFloat(p[i + 1]) / 255 / a,
                       blue: CGFloat(p[i + 2]) / 255 / a,
                       alpha: a)
    }

    /// Заливка «по похожему цвету» (как инструмент «Заливка» в Paint).
    func floodFill(x: Int, y: Int, color: NSColor) {
        guard x >= 0, y >= 0, x < width, y < height, let p = data else { return }
        let bpr = bytesPerRow
        let w = width, h = height
        let (r, g, b, a) = color.rgba8Premultiplied
        let newPixel: [UInt8] = [r, g, b, a]

        @inline(__always) func idx(_ x: Int, _ y: Int) -> Int { y * bpr + x * 4 }
        let start = idx(x, y)
        let target: [UInt8] = [p[start], p[start + 1], p[start + 2], p[start + 3]]
        if target == newPixel { return }

        @inline(__always) func matches(_ i: Int) -> Bool {
            p[i] == target[0] && p[i + 1] == target[1] && p[i + 2] == target[2] && p[i + 3] == target[3]
        }
        @inline(__always) func set(_ i: Int) {
            p[i] = newPixel[0]; p[i + 1] = newPixel[1]; p[i + 2] = newPixel[2]; p[i + 3] = newPixel[3]
        }

        // Scanline-заливка со стеком.
        var stack: [(Int, Int)] = [(x, y)]
        stack.reserveCapacity(1024)
        while let top = stack.popLast() {
            let sx = top.0, sy = top.1
            var x1 = sx
            while x1 >= 0 && matches(idx(x1, sy)) { x1 -= 1 }
            x1 += 1
            var spanAbove = false
            var spanBelow = false
            var cx = x1
            while cx < w && matches(idx(cx, sy)) {
                set(idx(cx, sy))
                if sy > 0 {
                    let m = matches(idx(cx, sy - 1))
                    if !spanAbove && m { stack.append((cx, sy - 1)); spanAbove = true }
                    else if spanAbove && !m { spanAbove = false }
                }
                if sy < h - 1 {
                    let m = matches(idx(cx, sy + 1))
                    if !spanBelow && m { stack.append((cx, sy + 1)); spanBelow = true }
                    else if spanBelow && !m { spanBelow = false }
                }
                cx += 1
            }
        }
    }

    /// Инвертирует цвета всего холста или прямоугольной области.
    func invertColors(in rect: CGRect? = nil) {
        guard let p = data else { return }
        let r = (rect ?? bounds).integral.intersection(bounds)
        guard !r.isEmpty else { return }
        let bpr = bytesPerRow
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) {
                let i = y * bpr + x * 4
                let a = p[i + 3]
                p[i] = a &- p[i]
                p[i + 1] = a &- p[i + 1]
                p[i + 2] = a &- p[i + 2]
            }
        }
    }

    /// Делает прозрачными все пиксели заданного цвета (режим «Прозрачное выделение»).
    static func makeTransparent(_ image: CGImage, color: NSColor) -> CGImage {
        let b = Bitmap(image: image)
        guard let p = b.data else { return image }
        let (r, g, bl, a) = color.rgba8Premultiplied
        let bpr = b.bytesPerRow
        for y in 0..<b.height {
            for x in 0..<b.width {
                let i = y * bpr + x * 4
                if p[i] == r && p[i + 1] == g && p[i + 2] == bl && p[i + 3] == a {
                    p[i] = 0; p[i + 1] = 0; p[i + 2] = 0; p[i + 3] = 0
                }
            }
        }
        return b.cgImage ?? image
    }

    static func inverted(_ image: CGImage) -> CGImage {
        let b = Bitmap(image: image)
        b.invertColors()
        return b.cgImage ?? image
    }

    // MARK: - Фрагменты

    func cropped(to rect: CGRect) -> CGImage? {
        let r = rect.integral.intersection(bounds)
        guard !r.isEmpty, let img = cgImage else { return nil }
        return img.cropping(to: r)
    }

    /// Вырезает фрагмент по произвольному контуру (контур в координатах холста).
    func cropped(toPath path: CGPath) -> CGImage? {
        let box = path.boundingBoxOfPath.integral.intersection(bounds)
        guard !box.isEmpty, let whole = cropped(to: box) else { return nil }
        let out = Bitmap(width: Int(box.width), height: Int(box.height), fill: nil)
        let ctx = out.context
        ctx.saveGState()
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.addPath(path)
        ctx.clip()
        Bitmap.drawImage(whole, in: box, context: ctx)
        ctx.restoreGState()
        return out.cgImage
    }

    func fill(rect: CGRect, color: NSColor) {
        context.saveGState()
        context.setFillColor(color.cgColorSRGB)
        context.fill(rect.integral)
        context.restoreGState()
    }

    func fill(path: CGPath, color: NSColor) {
        context.saveGState()
        context.setFillColor(color.cgColorSRGB)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    // MARK: - Трансформации (возвращают новый битмап)

    enum Rotation { case right90, left90, half }

    static func rotated(_ image: CGImage, _ rotation: Rotation) -> CGImage {
        let w = image.width, h = image.height
        let out: Bitmap
        let ctx: CGContext
        switch rotation {
        case .right90:
            out = Bitmap(width: h, height: w, fill: nil)
            ctx = out.context
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(h), y: 0)
            ctx.rotate(by: .pi / 2)
        case .left90:
            out = Bitmap(width: h, height: w, fill: nil)
            ctx = out.context
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(w))
            ctx.rotate(by: -.pi / 2)
        case .half:
            out = Bitmap(width: w, height: h, fill: nil)
            ctx = out.context
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
            ctx.rotate(by: .pi)
        }
        Bitmap.drawImage(image, in: CGRect(x: 0, y: 0, width: w, height: h), context: ctx)
        ctx.restoreGState()
        return out.cgImage ?? image
    }

    static func flipped(_ image: CGImage, horizontal: Bool) -> CGImage {
        let w = image.width, h = image.height
        let out = Bitmap(width: w, height: h, fill: nil)
        let ctx = out.context
        ctx.saveGState()
        if horizontal {
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.scaleBy(x: -1, y: 1)
        } else {
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
        }
        Bitmap.drawImage(image, in: CGRect(x: 0, y: 0, width: w, height: h), context: ctx)
        ctx.restoreGState()
        return out.cgImage ?? image
    }

    /// Масштабирование + наклон (как в диалоге «Изменение размеров и наклона»).
    static func resized(_ image: CGImage, to newSize: CGSize, skewX degrees: CGFloat, skewY: CGFloat, background: NSColor?) -> CGImage {
        let w = max(1, Int(newSize.width.rounded()))
        let h = max(1, Int(newSize.height.rounded()))
        let tx = tan(degrees * .pi / 180)
        let ty = tan(skewY * .pi / 180)
        let extraW = abs(tx) * CGFloat(h)
        let extraH = abs(ty) * CGFloat(w)
        let outW = w + Int(extraW.rounded(.up))
        let outH = h + Int(extraH.rounded(.up))
        let out = Bitmap(width: outW, height: outH, fill: background)
        let ctx = out.context
        ctx.saveGState()
        // Сдвиг, чтобы наклонённое изображение не вышло за границы.
        ctx.translateBy(x: tx < 0 ? extraW : 0, y: ty < 0 ? extraH : 0)
        ctx.concatenate(CGAffineTransform(a: 1, b: ty, c: tx, d: 1, tx: 0, ty: 0))
        Bitmap.drawImage(image, in: CGRect(x: 0, y: 0, width: w, height: h), context: ctx, interpolation: .high)
        ctx.restoreGState()
        return out.cgImage ?? image
    }

    // MARK: - Файлы

    static func load(from url: URL) -> CGImage? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        // Берём лучшее представление в пикселях.
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
            rect = CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    func data(for fileType: NSBitmapImageRep.FileType) -> Data? {
        guard let img = cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = NSSize(width: width, height: height)
        var props: [NSBitmapImageRep.PropertyKey: Any] = [:]
        if fileType == .jpeg { props[.compressionFactor] = 0.92 }
        if fileType == .jpeg || fileType == .bmp {
            // У этих форматов нет прозрачности — кладём на белый фон.
            let flat = Bitmap(width: width, height: height, fill: .white)
            flat.draw(img, in: bounds)
            if let f = flat.cgImage {
                let frep = NSBitmapImageRep(cgImage: f)
                return frep.representation(using: fileType, properties: props)
            }
        }
        return rep.representation(using: fileType, properties: props)
    }
}

extension NSColor {
    /// Цвет в sRGB (для CoreGraphics).
    var srgb: NSColor { usingColorSpace(.sRGB) ?? self }

    var cgColorSRGB: CGColor { srgb.cgColor }

    /// Компоненты в формате RGBA8 premultiplied — ровно как хранится в битмапе.
    var rgba8Premultiplied: (UInt8, UInt8, UInt8, UInt8) {
        let c = srgb
        let a = c.alphaComponent
        func q(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * a * 255).rounded()))) }
        return (q(c.redComponent), q(c.greenComponent), q(c.blueComponent), UInt8(max(0, min(255, (a * 255).rounded()))))
    }

    var hexString: String {
        let c = srgb
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    convenience init(r: Int, g: Int, b: Int) {
        self.init(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
}
