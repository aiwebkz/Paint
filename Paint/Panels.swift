import Foundation
import AppKit
import SwiftUI

// MARK: - Колонка инструментов (слева, как в Preview/Pixelmator)

struct ToolColumn: View {
    @ObservedObject var doc: PaintDocument

    private let groups: [[PaintTool]] = [
        [.selectRect, .selectFree],
        [.pencil, .brush, .fill, .text, .eraser],
        [.picker, .magnifier],
        [.shape]
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                ForEach(group) { t in toolButton(t) }
                if index < groups.count - 1 {
                    Divider().frame(width: 24).padding(.vertical, 3)
                }
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .frame(width: 52)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func toolButton(_ t: PaintTool) -> some View {
        let selected = doc.tool == t
        return Button {
            doc.tool = t
        } label: {
            Image(systemName: t.symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 36, height: 30)
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .background(selected ? Color.accentColor.opacity(0.18) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(t.title)
    }
}

// MARK: - Инспектор (справа): параметры инструмента и цвета

struct InspectorView: View {
    @ObservedObject var doc: PaintDocument

    private static let fontSizes: [CGFloat] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72]

    var body: some View {
        Form {
            toolSection
            colorsSection
        }
        .formStyle(.grouped)
        .controlSize(.small)
    }

    // MARK: Инструмент

    @ViewBuilder
    private var toolSection: some View {
        Section {
            switch doc.tool {
            case .pencil, .eraser:
                widthPicker
            case .brush:
                Picker("Кисть", selection: $doc.brush) {
                    ForEach(BrushKind.allCases) { b in
                        Label(b.title, systemImage: b.symbol).tag(b)
                    }
                }
                widthPicker
            case .shape:
                shapeGrid
                Picker("Контур", selection: $doc.outline) {
                    ForEach(OutlineStyle.allCases) { o in Text(o.title).tag(o) }
                }
                Picker("Заливка", selection: $doc.shapeFill) {
                    ForEach(ShapeFill.allCases) { f in Text(f.title).tag(f) }
                }
                widthPicker
            case .text:
                textOptions
            case .selectRect, .selectFree:
                selectionOptions
            case .fill:
                hint("Щёлкните область, чтобы залить её Цветом 1. Правая кнопка мыши — Цветом 2.")
            case .picker:
                hint("Щёлкните по изображению, чтобы взять Цвет 1. Правая кнопка — Цвет 2. После выбора вернётся предыдущий инструмент.")
            case .magnifier:
                hint("Щелчок — увеличить, правая кнопка — уменьшить. Также работает Cmd + колесо мыши и жест «щипок».")
            }
        } header: {
            Label(doc.tool.title, systemImage: doc.tool.symbol)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).font(.callout)
    }

    private var widthPicker: some View {
        Picker("Толщина", selection: $doc.lineWidth) {
            ForEach(doc.tool.lineWidths, id: \.self) { w in
                Text("\(Int(w)) пкс").tag(w)
            }
        }
        .pickerStyle(.segmented)
    }

    private var shapeGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
            ForEach(ShapeKind.allCases) { s in
                let selected = doc.shape == s
                Button {
                    doc.shape = s
                } label: {
                    ShapeIcon(kind: s, size: 22)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(s.title)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var textOptions: some View {
        Picker("Шрифт", selection: $doc.fontFamily) {
            ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { f in
                Text(f).tag(f)
            }
        }
        Picker("Размер", selection: $doc.fontSize) {
            ForEach(InspectorView.fontSizes, id: \.self) { s in
                Text("\(Int(s))").tag(s)
            }
        }
        LabeledContent("Начертание") {
            HStack(spacing: 2) {
                Toggle(isOn: $doc.textBold) { Image(systemName: "bold") }.help("Полужирный")
                Toggle(isOn: $doc.textItalic) { Image(systemName: "italic") }.help("Курсив")
                Toggle(isOn: $doc.textUnderline) { Image(systemName: "underline") }.help("Подчёркнутый")
                Toggle(isOn: $doc.textStrikethrough) { Image(systemName: "strikethrough") }.help("Зачёркнутый")
            }
            .toggleStyle(.button)
        }
        Picker("Фон", selection: $doc.textOpaqueBackground) {
            Text("Прозрачный").tag(false)
            Text("Непрозрачный").tag(true)
        }
    }

    @ViewBuilder
    private var selectionOptions: some View {
        Toggle("Прозрачное выделение", isOn: $doc.transparentSelection)
        LabeledContent("Размер") {
            if let sel = doc.selection {
                Text("\(Int(sel.rect.width)) × \(Int(sel.rect.height)) пкс")
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
        HStack {
            Button("Выделить всё") { doc.selectAll() }
            Button("Обрезать") { doc.crop() }.disabled(doc.selection == nil)
            Button("Удалить") { doc.deleteSelection() }.disabled(doc.selection == nil)
        }
    }

    // MARK: Цвета

    private var colorsSection: some View {
        Section("Цвета") {
            HStack(spacing: 14) {
                colorSlot(slot: 1, color: doc.color1, title: "Цвет 1")
                colorSlot(slot: 2, color: doc.color2, title: "Цвет 2")
                Button {
                    let c = doc.color1
                    doc.color1 = doc.color2
                    doc.color2 = c
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .help("Поменять цвета местами")
                Spacer()
                Button("Изменить…") { doc.showColorEditor() }
                    .help("Системная панель цветов (Cmd+Shift+C)")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 4), count: 10), spacing: 4) {
                ForEach(0..<20, id: \.self) { i in
                    paletteSwatch(doc.paletteColors[i])
                }
                ForEach(0..<10, id: \.self) { i in
                    if i < doc.customColors.count {
                        paletteSwatch(doc.customColors[i])
                    } else {
                        ColorSwatch(color: nil, size: 18, onLeftClick: { doc.showColorEditor() }, onRightClick: {})
                            .frame(width: 18, height: 18)
                    }
                }
            }
            .padding(.vertical, 2)

            Text("Щелчок — задать активный цвет, правая кнопка — второй цвет.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func colorSlot(slot: Int, color: NSColor, title: String) -> some View {
        VStack(spacing: 3) {
            ColorSwatch(color: color, size: 30, isSelected: doc.activeColorSlot == slot,
                        onLeftClick: { doc.activeColorSlot = slot }, onRightClick: { doc.activeColorSlot = slot })
                .frame(width: 30, height: 30)
            Text(title).font(.caption2).foregroundStyle(doc.activeColorSlot == slot ? Color.accentColor : Color.secondary)
        }
        .help(slot == 1 ? "Цвет 1 (передний план): карандаш, кисти, контур фигур" : "Цвет 2 (фон): ластик, заливка фигур, правая кнопка мыши")
    }

    private func paletteSwatch(_ c: NSColor) -> some View {
        ColorSwatch(color: c, size: 18, isSelected: false,
                    onLeftClick: { doc.setActiveColor(c) },
                    onRightClick: { doc.setColor(c, slot: doc.activeColorSlot == 1 ? 2 : 1) })
            .frame(width: 18, height: 18)
    }
}

/// Иконка фигуры — рисуется реальным контуром фигуры.
struct ShapeIcon: View {
    var kind: ShapeKind
    var size: CGFloat = 18

    var body: some View {
        Canvas { ctx, sz in
            let side = min(sz.width, sz.height) - 8
            let r = CGRect(x: (sz.width - side) / 2, y: (sz.height - side) / 2, width: side, height: side)
            let path: Path
            switch kind {
            case .line:
                var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); path = p
            case .curve:
                var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.maxY))
                p.addCurve(to: CGPoint(x: r.maxX, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY), control2: CGPoint(x: r.maxX, y: r.maxY)); path = p
            case .polygon:
                var p = Path()
                p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX - 2, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.midX + 3, y: r.maxY)); p.closeSubpath(); path = p
            default:
                path = Path(kind.path(in: r))
            }
            ctx.stroke(path, with: .foreground, lineWidth: 1.3)
        }
        .frame(height: size + 6)
        .frame(minWidth: size + 6)
    }
}

// MARK: - Строка состояния

struct StatusBarView: View {
    @ObservedObject var doc: PaintDocument

    private var zoomIndexBinding: Binding<Double> {
        Binding(
            get: {
                let levels = PaintDocument.zoomLevels
                var best = 0
                for (i, z) in levels.enumerated() where abs(z - doc.zoom) < abs(levels[best] - doc.zoom) { best = i }
                return Double(best)
            },
            set: { v in
                let i = max(0, min(PaintDocument.zoomLevels.count - 1, Int(v.rounded())))
                doc.zoom = PaintDocument.zoomLevels[i]
            }
        )
    }

    var body: some View {
        HStack(spacing: 16) {
            Label(doc.cursorPosition.map { "\(Int($0.x)), \(Int($0.y))" } ?? "—", systemImage: "plus.viewfinder")
                .frame(width: 110, alignment: .leading)
            Label(selectionText, systemImage: "rectangle.dashed")
                .frame(width: 110, alignment: .leading)
            Label("\(Int(doc.canvasSize.width)) × \(Int(doc.canvasSize.height)) пкс", systemImage: "photo")
            if let s = doc.fileSize {
                Label(ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file), systemImage: "doc")
            }
            Spacer()
            HStack(spacing: 6) {
                Button { doc.zoomOut() } label: { Image(systemName: "minus") }
                Slider(value: zoomIndexBinding, in: 0...Double(PaintDocument.zoomLevels.count - 1), step: 1)
                    .frame(width: 120)
                    .controlSize(.mini)
                Button { doc.zoomIn() } label: { Image(systemName: "plus") }
                Text(zoomPercent).monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            .buttonStyle(.borderless)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(.bar)
    }

    private var zoomPercent: String {
        let p = doc.zoom * 100
        return (p == p.rounded() ? "\(Int(p))" : String(format: "%.1f", p)) + " %"
    }

    private var selectionText: String {
        if let s = doc.dragSize { return "\(Int(s.width)) × \(Int(s.height))" }
        if let sel = doc.selection { return "\(Int(sel.rect.width)) × \(Int(sel.rect.height))" }
        return "—"
    }
}
