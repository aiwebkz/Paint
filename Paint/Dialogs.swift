import Foundation
import AppKit
import SwiftUI

/// Диалог «Изменение размеров и наклона».
struct ResizeSheet: View {
    @ObservedObject var doc: PaintDocument
    @Environment(\.dismiss) private var dismiss

    @State private var byPercent = true
    @State private var horizontal: Double = 100
    @State private var vertical: Double = 100
    @State private var keepAspect = true
    @State private var skewX: Double = 0
    @State private var skewY: Double = 0
    @FocusState private var focusedField: Field?

    private enum Field { case width, height }

    private var baseSize: CGSize {
        if let sel = doc.selection { return sel.rect.size }
        return doc.canvasSize
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Единицы", selection: $byPercent) {
                        Text("Проценты").tag(true)
                        Text("Пиксели").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: byPercent) { _, newValue in
                        if newValue {
                            horizontal = (horizontal / baseSize.width * 100).rounded()
                            vertical = (vertical / baseSize.height * 100).rounded()
                        } else {
                            horizontal = (baseSize.width * horizontal / 100).rounded()
                            vertical = (baseSize.height * vertical / 100).rounded()
                        }
                    }

                    TextField("По горизонтали", value: $horizontal, format: .number)
                        .focused($focusedField, equals: .width)
                        .onChange(of: horizontal) { _, v in
                            if keepAspect && focusedField == .width { vertical = aspectLinked(v, fromWidth: true) }
                        }
                    TextField("По вертикали", value: $vertical, format: .number)
                        .focused($focusedField, equals: .height)
                        .onChange(of: vertical) { _, v in
                            if keepAspect && focusedField == .height { horizontal = aspectLinked(v, fromWidth: false) }
                        }
                    Toggle("Сохранять пропорции", isOn: $keepAspect)
                } header: {
                    Text("Изменить размер")
                } footer: {
                    Text(doc.selection == nil
                         ? "Применяется ко всему изображению (\(Int(baseSize.width)) × \(Int(baseSize.height)) пкс)."
                         : "Применяется к выделенной области (\(Int(baseSize.width)) × \(Int(baseSize.height)) пкс).")
                }

                Section("Наклон (градусы)") {
                    TextField("По горизонтали", value: $skewX, format: .number)
                    TextField("По вертикали", value: $skewY, format: .number)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("ОК") { apply() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 420, height: 400)
        .navigationTitle("Изменение размеров и наклона")
        .onAppear {
            if !byPercent {
                horizontal = baseSize.width
                vertical = baseSize.height
            }
        }
    }

    private func aspectLinked(_ value: Double, fromWidth: Bool) -> Double {
        if byPercent { return value }
        let ratio = baseSize.height / baseSize.width
        return fromWidth ? (value * ratio).rounded() : (value / ratio).rounded()
    }

    private func apply() {
        let w: CGFloat
        let h: CGFloat
        if byPercent {
            w = baseSize.width * horizontal / 100
            h = baseSize.height * vertical / 100
        } else {
            w = horizontal
            h = vertical
        }
        let sx = max(-89, min(89, skewX))
        let sy = max(-89, min(89, skewY))
        guard w >= 1, h >= 1, w <= 20000, h <= 20000 else {
            NSSound.beep()
            return
        }
        doc.resizeImage(width: w, height: h, skewX: sx, skewY: sy)
        dismiss()
    }
}

/// Диалог «Свойства изображения».
struct PropertiesSheet: View {
    @ObservedObject var doc: PaintDocument
    @Environment(\.dismiss) private var dismiss

    @State private var width: Int = 0
    @State private var height: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Файл") {
                    LabeledContent("Имя", value: doc.fileURL?.lastPathComponent ?? "Безымянный")
                    LabeledContent("Последнее сохранение", value: lastSaved)
                    LabeledContent("Размер на диске", value: doc.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "Недоступно")
                    LabeledContent("Разрешение", value: "72 точки/дюйм")
                }
                Section {
                    TextField("Ширина (пкс)", value: $width, format: .number)
                    TextField("Высота (пкс)", value: $height, format: .number)
                } header: {
                    Text("Размер холста")
                } footer: {
                    Text("При уменьшении изображение обрезается, при увеличении поле заполняется Цветом 2.")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("По умолчанию") {
                    width = Int(PaintDocument.defaultSize.width)
                    height = Int(PaintDocument.defaultSize.height)
                }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("ОК") {
                    guard width >= 1, height >= 1, width <= 20000, height <= 20000 else { NSSound.beep(); return }
                    doc.resizeCanvas(width: width, height: height)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 440, height: 380)
        .navigationTitle("Свойства изображения")
        .onAppear {
            width = Int(doc.canvasSize.width)
            height = Int(doc.canvasSize.height)
        }
    }

    private var lastSaved: String {
        guard let url = doc.fileURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date else {
            return "Недоступно"
        }
        return date.formatted(date: .numeric, time: .shortened)
    }
}
