import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics
import UniformTypeIdentifiers

// MARK: - Выделение

struct Selection {
    /// Текущее положение выделения в координатах холста (целые пиксели).
    var rect: CGRect
    /// Контур произвольной области относительно rect.origin (nil — прямоугольник).
    var freePath: CGPath?
    /// «Поднятые» пиксели — появляются, как только выделение начали двигать/трансформировать.
    var floating: CGImage?

    var isFloating: Bool { floating != nil }

    /// Контур в абсолютных координатах холста.
    var absolutePath: CGPath? {
        guard let p = freePath else { return nil }
        var t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
        return p.copy(using: &t)
    }
}

enum RibbonTab: String, CaseIterable, Identifiable {
    case home, view, text
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Главная"
        case .view: return "Вид"
        case .text: return "Текст"
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png, jpeg, bmp, gif, tiff
    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: return "Изображение в формате PNG"
        case .jpeg: return "Изображение в формате JPEG"
        case .bmp: return "Изображение в формате BMP"
        case .gif: return "Изображение в формате GIF"
        case .tiff: return "Изображение в формате TIFF"
        }
    }
    var ext: String { self == .jpeg ? "jpg" : rawValue }
    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .bmp: return .bmp
        case .gif: return .gif
        case .tiff: return .tiff
        }
    }
    var fileType: NSBitmapImageRep.FileType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .bmp: return .bmp
        case .gif: return .gif
        case .tiff: return .tiff
        }
    }
    static func from(url: URL) -> ImageFormat {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "bmp", "dib": return .bmp
        case "gif": return .gif
        case "tif", "tiff": return .tiff
        default: return .png
        }
    }
}

// MARK: - Документ

@MainActor
final class PaintDocument: NSObject, ObservableObject {

    static let zoomLevels: [CGFloat] = [0.125, 0.25, 0.5, 1, 2, 3, 4, 5, 6, 7, 8]
    static let defaultSize = CGSize(width: 800, height: 600)

    // Холст
    @Published var bitmap: Bitmap
    @Published private(set) var bitmapVersion = 0

    // Инструменты
    @Published var tool: PaintTool = .pencil {
        didSet { if oldValue != tool { toolDidChange(from: oldValue) } }
    }
    @Published var brush: BrushKind = .brush
    @Published var shape: ShapeKind = .rectangle
    @Published var lineWidth: CGFloat = 3
    @Published var outline: OutlineStyle = .solid
    @Published var shapeFill: ShapeFill = .none

    // Цвета
    @Published var color1: NSColor = .black
    @Published var color2: NSColor = .white
    @Published var activeColorSlot: Int = 1
    @Published var customColors: [NSColor] = []

    // Вид
    @Published var zoom: CGFloat = 1
    @Published var showGrid = false
    @Published var showRulers = false
    @Published var showStatusBar = true
    @Published var ribbonTab: RibbonTab = .home
    @Published var ribbonCollapsed = false
    @Published var showInspector = true

    // Выделение
    @Published var transparentSelection = false
    @Published var selection: Selection?

    // Текст
    @Published var fontFamily: String = "Helvetica"
    @Published var fontSize: CGFloat = 12
    @Published var textBold = false
    @Published var textItalic = false
    @Published var textUnderline = false
    @Published var textStrikethrough = false
    @Published var textOpaqueBackground = false
    @Published var isEditingText = false

    // Состояние
    @Published var cursorPosition: CGPoint?
    @Published var dragSize: CGSize?
    @Published var fileURL: URL?
    @Published var fileSize: Int?
    @Published var isDirty = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    /// Запрос холсту прокрутиться к точке (после изменения масштаба лупой).
    @Published var scrollRequest: CGPoint?
    /// Запрос холсту завершить/закоммитить то, что он сейчас делает (текст, многоугольник…).
    @Published var commitRequestVersion = 0

    // Диалоги
    @Published var showResizeDialog = false
    @Published var showPropertiesDialog = false

    private var undoStack: [CGImage] = []
    private var redoStack: [CGImage] = []
    private let maxUndo = 50

    override init() {
        bitmap = Bitmap(width: Int(PaintDocument.defaultSize.width), height: Int(PaintDocument.defaultSize.height))
        super.init()
    }

    var title: String {
        (fileURL?.lastPathComponent ?? "Безымянный") + " – Paint"
    }

    var canvasSize: CGSize { bitmap.size }

    // MARK: Изменения и undo

    /// Вызывать перед любым изменением холста.
    func pushUndo() {
        guard let img = bitmap.cgImage else { return }
        undoStack.append(img)
        if undoStack.count > maxUndo { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    /// Вызывать после изменения холста.
    func markChanged() {
        bitmapVersion += 1
        isDirty = true
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func undo() {
        requestCommit()
        guard let img = undoStack.popLast() else { return }
        if let cur = bitmap.cgImage { redoStack.append(cur) }
        selection = nil
        bitmap = Bitmap(image: img)
        markChanged()
        updateUndoFlags()
    }

    func redo() {
        requestCommit()
        guard let img = redoStack.popLast() else { return }
        if let cur = bitmap.cgImage { undoStack.append(cur) }
        selection = nil
        bitmap = Bitmap(image: img)
        markChanged()
        updateUndoFlags()
    }

    private func replaceBitmap(with image: CGImage) {
        bitmap = Bitmap(image: image)
        markChanged()
    }

    /// Просит холст завершить незаконченную операцию (ввод текста, многоугольник, кривую).
    func requestCommit() {
        commitRequestVersion += 1
    }

    private func toolDidChange(from old: PaintTool) {
        requestCommit()
        if tool != .selectRect && tool != .selectFree {
            commitSelection()
        }
        if tool == .text { ribbonTab = .text } else if ribbonTab == .text { ribbonTab = .home }
        if !tool.lineWidths.contains(lineWidth) {
            lineWidth = tool.lineWidths.first ?? 1
        }
    }

    // MARK: Цвета

    var paletteColors: [NSColor] {
        [
            NSColor(r: 0, g: 0, b: 0), NSColor(r: 127, g: 127, b: 127), NSColor(r: 136, g: 0, b: 21),
            NSColor(r: 237, g: 28, b: 36), NSColor(r: 255, g: 127, b: 39), NSColor(r: 255, g: 242, b: 0),
            NSColor(r: 34, g: 177, b: 76), NSColor(r: 0, g: 162, b: 232), NSColor(r: 63, g: 72, b: 204),
            NSColor(r: 163, g: 73, b: 164),
            NSColor(r: 255, g: 255, b: 255), NSColor(r: 195, g: 195, b: 195), NSColor(r: 185, g: 122, b: 87),
            NSColor(r: 255, g: 174, b: 201), NSColor(r: 255, g: 201, b: 14), NSColor(r: 239, g: 228, b: 176),
            NSColor(r: 181, g: 230, b: 29), NSColor(r: 153, g: 217, b: 234), NSColor(r: 112, g: 146, b: 190),
            NSColor(r: 200, g: 191, b: 231)
        ]
    }

    func setColor(_ color: NSColor, slot: Int) {
        if slot == 1 { color1 = color } else { color2 = color }
    }

    func setActiveColor(_ color: NSColor) {
        setColor(color, slot: activeColorSlot)
    }

    func addCustomColor(_ color: NSColor) {
        customColors.removeAll { $0.hexString == color.hexString }
        customColors.insert(color, at: 0)
        if customColors.count > 10 { customColors.removeLast(customColors.count - 10) }
    }

    func showColorEditor() {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.showsAlpha = false
        panel.color = activeColorSlot == 1 ? color1 : color2
        panel.isContinuous = true
        panel.orderFront(nil)
        NotificationCenter.default.addObserver(self, selector: #selector(colorPanelClosed(_:)), name: NSWindow.willCloseNotification, object: panel)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        setActiveColor(sender.color.srgb)
    }

    @objc private func colorPanelClosed(_ note: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: NSColorPanel.shared)
        addCustomColor(activeColorSlot == 1 ? color1 : color2)
    }

    // MARK: Шрифт

    var currentFont: NSFont {
        var font = NSFont(name: fontFamily, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
        let fm = NSFontManager.shared
        if textBold { font = fm.convert(font, toHaveTrait: .boldFontMask) }
        if textItalic { font = fm.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    var textAttributes: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: currentFont, .foregroundColor: color1]
        if textUnderline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if textStrikethrough { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    // MARK: Масштаб

    func zoomIn() {
        if let next = PaintDocument.zoomLevels.first(where: { $0 > zoom + 0.001 }) { zoom = next }
    }

    func zoomOut() {
        if let prev = PaintDocument.zoomLevels.last(where: { $0 < zoom - 0.001 }) { zoom = prev }
    }

    func zoomIn(at point: CGPoint) {
        zoomIn()
        scrollRequest = point
    }

    func zoomOut(at point: CGPoint) {
        zoomOut()
        scrollRequest = point
    }

    // MARK: Выделение

    func selectAll() {
        requestCommit()
        commitSelection()
        tool = .selectRect
        selection = Selection(rect: bitmap.bounds, freePath: nil, floating: nil)
    }

    /// Снимает выделение, «приклеивая» плавающий фрагмент к холсту.
    func commitSelection() {
        guard let sel = selection else { return }
        if let img = sel.floating {
            bitmap.draw(img, in: sel.rect)
            markChanged()
        }
        selection = nil
    }

    /// Поднимает пиксели выделения (перед перемещением/трансформацией).
    @discardableResult
    func liftSelection() -> Bool {
        guard var sel = selection else { return false }
        if sel.isFloating { return true }
        let r = sel.rect.integral.intersection(bitmap.bounds)
        guard !r.isEmpty else { selection = nil; return false }
        pushUndo()
        var image: CGImage?
        if let path = sel.absolutePath {
            image = bitmap.cropped(toPath: path)
            bitmap.fill(path: path, color: color2)
        } else {
            image = bitmap.cropped(to: r)
            bitmap.fill(rect: r, color: color2)
        }
        guard var img = image else { selection = nil; return false }
        if transparentSelection { img = Bitmap.makeTransparent(img, color: color2) }
        sel.rect = r
        sel.floating = img
        selection = sel
        markChanged()
        return true
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        if sel.isFloating {
            selection = nil
            markChanged()
            return
        }
        pushUndo()
        if let path = sel.absolutePath { bitmap.fill(path: path, color: color2) }
        else { bitmap.fill(rect: sel.rect, color: color2) }
        selection = nil
        markChanged()
    }

    /// Изображение выделенной области (без изменения холста).
    func selectionImage() -> CGImage? {
        guard let sel = selection else { return nil }
        if let f = sel.floating { return f }
        if let path = sel.absolutePath { return bitmap.cropped(toPath: path) }
        return bitmap.cropped(to: sel.rect)
    }

    func moveSelection(by delta: CGSize) {
        guard liftSelection(), var sel = selection else { return }
        sel.rect.origin.x += delta.width
        sel.rect.origin.y += delta.height
        selection = sel
    }

    func invertSelection() {
        guard let sel = selection, !sel.isFloating else { return }
        // Инверсия прямоугольного выделения: выделяем весь холст, «вырезая» прямоугольник.
        let p = CGMutablePath()
        p.addRect(bitmap.bounds)
        if let ap = sel.absolutePath { p.addPath(ap) } else { p.addRect(sel.rect) }
        selection = Selection(rect: bitmap.bounds, freePath: p, floating: nil)
    }

    // MARK: Буфер обмена

    func copySelection() {
        requestCommit()
        guard let img = selectionImage() else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let rep = NSBitmapImageRep(cgImage: img)
        if let png = rep.representation(using: .png, properties: [:]) {
            pb.setData(png, forType: .png)
        }
        if let tiff = rep.representation(using: .tiff, properties: [:]) {
            pb.setData(tiff, forType: .tiff)
        }
    }

    func cutSelection() {
        guard selection != nil else { return }
        copySelection()
        deleteSelection()
    }

    var canPaste: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    func paste() {
        requestCommit()
        guard let images = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
              let image = images.first else { return }
        var rect = CGRect(origin: .zero, size: image.size)
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
            rect = CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
        pasteImage(cg)
    }

    func pasteFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.title = "Вставить из файла"
        panel.prompt = "Открыть"
        guard panel.runModal() == .OK, let url = panel.url, let cg = Bitmap.load(from: url) else { return }
        pasteImage(cg)
    }

    func pasteImage(_ cg: CGImage) {
        commitSelection()
        pushUndo()
        // Если вставляемое изображение больше холста — Paint расширяет холст.
        if cg.width > bitmap.width || cg.height > bitmap.height {
            resizeCanvas(width: max(cg.width, bitmap.width), height: max(cg.height, bitmap.height), pushUndo: false)
        }
        var img = cg
        if transparentSelection { img = Bitmap.makeTransparent(img, color: color2) }
        tool = .selectRect
        selection = Selection(rect: CGRect(x: 0, y: 0, width: cg.width, height: cg.height), freePath: nil, floating: img)
        isDirty = true
    }

    // MARK: Изображение

    func crop() {
        requestCommit()
        guard let sel = selection else { return }
        let r = sel.rect.integral.intersection(bitmap.bounds)
        guard !r.isEmpty else { return }
        let img = selectionImage()
        pushUndo()
        let out = Bitmap(width: Int(r.width), height: Int(r.height), fill: color2)
        if let img = img { out.draw(img, in: CGRect(origin: .zero, size: r.size)) }
        selection = nil
        bitmap = out
        markChanged()
    }

    func rotate(_ rotation: Bitmap.Rotation) {
        requestCommit()
        if selection != nil {
            guard liftSelection(), var sel = selection, let f = sel.floating else { return }
            let rotated = Bitmap.rotated(f, rotation)
            let center = CGPoint(x: sel.rect.midX, y: sel.rect.midY)
            sel.rect = CGRect(x: (center.x - CGFloat(rotated.width) / 2).rounded(), y: (center.y - CGFloat(rotated.height) / 2).rounded(),
                              width: CGFloat(rotated.width), height: CGFloat(rotated.height))
            sel.freePath = nil
            sel.floating = rotated
            selection = sel
            markChanged()
            return
        }
        guard let img = bitmap.cgImage else { return }
        pushUndo()
        replaceBitmap(with: Bitmap.rotated(img, rotation))
    }

    func flip(horizontal: Bool) {
        requestCommit()
        if selection != nil {
            guard liftSelection(), var sel = selection, let f = sel.floating else { return }
            sel.floating = Bitmap.flipped(f, horizontal: horizontal)
            sel.freePath = nil
            selection = sel
            markChanged()
            return
        }
        guard let img = bitmap.cgImage else { return }
        pushUndo()
        replaceBitmap(with: Bitmap.flipped(img, horizontal: horizontal))
    }

    func invertColors() {
        requestCommit()
        if selection != nil {
            guard liftSelection(), var sel = selection, let f = sel.floating else { return }
            sel.floating = Bitmap.inverted(f)
            selection = sel
            markChanged()
            return
        }
        pushUndo()
        bitmap.invertColors()
        markChanged()
    }

    /// «Изменение размеров и наклона».
    func resizeImage(width: CGFloat, height: CGFloat, skewX: CGFloat, skewY: CGFloat) {
        requestCommit()
        if selection != nil {
            guard liftSelection(), var sel = selection, let f = sel.floating else { return }
            let out = Bitmap.resized(f, to: CGSize(width: width, height: height), skewX: skewX, skewY: skewY, background: nil)
            sel.rect.size = CGSize(width: out.width, height: out.height)
            sel.freePath = nil
            sel.floating = out
            selection = sel
            markChanged()
            return
        }
        guard let img = bitmap.cgImage else { return }
        pushUndo()
        replaceBitmap(with: Bitmap.resized(img, to: CGSize(width: width, height: height), skewX: skewX, skewY: skewY, background: color2))
    }

    /// Изменение размера холста (обрезка/добавление поля цветом фона).
    func resizeCanvas(width: Int, height: Int, pushUndo doPush: Bool = true) {
        requestCommit()
        commitSelection()
        let w = max(1, min(20000, width)), h = max(1, min(20000, height))
        guard w != bitmap.width || h != bitmap.height else { return }
        if doPush { pushUndo() }
        let out = Bitmap(width: w, height: h, fill: color2)
        if let img = bitmap.cgImage { out.draw(img, in: bitmap.bounds) }
        bitmap = out
        markChanged()
    }

    // MARK: Файлы

    /// Возвращает false, если пользователь отменил операцию.
    @discardableResult
    func confirmDiscardChanges() -> Bool {
        requestCommit()
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Сохранить изменения в файле «\(fileURL?.lastPathComponent ?? "Безымянный")»?"
        alert.informativeText = "Если не сохранить, изменения будут потеряны."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Не сохранять")
        alert.addButton(withTitle: "Отмена")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return save()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func newImage() {
        guard confirmDiscardChanges() else { return }
        commitSelection()
        selection = nil
        bitmap = Bitmap(width: Int(PaintDocument.defaultSize.width), height: Int(PaintDocument.defaultSize.height))
        undoStack.removeAll(); redoStack.removeAll(); updateUndoFlags()
        fileURL = nil
        fileSize = nil
        isDirty = false
        zoom = 1
        bitmapVersion += 1
    }

    func open() {
        guard confirmDiscardChanges() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .bmp, .gif, .tiff, .heic, .image]
        panel.title = "Открытие"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func open(url: URL) {
        guard let cg = Bitmap.load(from: url) else {
            let alert = NSAlert()
            alert.messageText = "Paint не может открыть этот файл."
            alert.informativeText = "Файл не является допустимым точечным рисунком или его формат не поддерживается."
            alert.runModal()
            return
        }
        commitSelection()
        selection = nil
        bitmap = Bitmap(image: cg)
        undoStack.removeAll(); redoStack.removeAll(); updateUndoFlags()
        fileURL = url
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attrs[.size] as? Int {
            fileSize = size
        } else {
            fileSize = nil
        }
        isDirty = false
        zoom = 1
        bitmapVersion += 1
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    @discardableResult
    func save() -> Bool {
        requestCommit()
        if let url = fileURL {
            return write(to: url, format: ImageFormat.from(url: url))
        }
        return saveAs(format: .png)
    }

    @discardableResult
    func saveAs(format: ImageFormat) -> Bool {
        requestCommit()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.utType]
        panel.canCreateDirectories = true
        panel.title = "Сохранить как"
        panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Безымянный") + "." + format.ext
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return write(to: url, format: format)
    }

    private func write(to url: URL, format: ImageFormat) -> Bool {
        commitSelection()
        guard let data = bitmap.data(for: format.fileType) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            fileURL = url
            fileSize = data.count
            isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            return true
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return false
        }
    }

    func printImage() {
        requestCommit()
        commitSelection()
        guard let cg = bitmap.cgImage else { return }
        let image = NSImage(cgImage: cg, size: bitmap.size)
        let view = NSImageView(frame: NSRect(origin: .zero, size: bitmap.size))
        view.image = image
        view.imageScaling = .scaleProportionallyDown
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = true
        op.run()
    }

    func setAsDesktopBackground() {
        requestCommit()
        guard let data = bitmap.data(for: .png) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paint-wallpaper-\(Int(Date().timeIntervalSince1970)).png")
        do {
            try data.write(to: url)
            if let screen = NSScreen.main {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
