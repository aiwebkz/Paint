import Foundation
import AppKit
import SwiftUI

@main
struct PaintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var doc = PaintDocument.shared

    var body: some Scene {
        Window("Paint", id: "main") {
            ContentView(doc: doc)
        }
        .defaultSize(width: 1180, height: 780)
        .windowToolbarStyle(.unified)
        .windowToolbarLabelStyle(fixed: .iconOnly)
        .commands {
            PaintCommands(doc: doc)
        }
    }
}

extension PaintDocument {
    static let shared = PaintDocument()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        PaintDocument.shared.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        let doc = PaintDocument.shared
        guard doc.confirmDiscardChanges() else { return }
        doc.open(url: url)
    }
}

// MARK: - Меню

struct PaintCommands: Commands {
    @ObservedObject var doc: PaintDocument

    /// Если сейчас редактируется текст на холсте — передать стандартное действие текстовому полю.
    private func forwardIfEditing(_ selector: Selector, else action: () -> Void) {
        if doc.isEditingText {
            NSApp.sendAction(selector, to: nil, from: nil)
        } else {
            action()
        }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Создать") { doc.newImage() }
                .keyboardShortcut("n", modifiers: .command)
            Button("Открыть…") { doc.open() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Сохранить") { doc.save() }
                .keyboardShortcut("s", modifiers: .command)
            Menu("Сохранить как") {
                ForEach(ImageFormat.allCases) { f in
                    Button(f.title) { doc.saveAs(format: f) }
                }
            }
            Divider()
            Button("Свойства изображения…") { doc.showPropertiesDialog = true }
                .keyboardShortcut("e", modifiers: .command)
            Button("Сделать фоном рабочего стола") { doc.setAsDesktopBackground() }
        }
        CommandGroup(replacing: .printItem) {
            Button("Печать…") { doc.printImage() }
                .keyboardShortcut("p", modifiers: .command)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Отменить") {
                forwardIfEditing(Selector(("undo:"))) { doc.undo() }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!doc.canUndo && !doc.isEditingText)
            Button("Повторить") {
                forwardIfEditing(Selector(("redo:"))) { doc.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!doc.canRedo && !doc.isEditingText)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Вырезать") { forwardIfEditing(#selector(NSText.cut(_:))) { doc.cutSelection() } }
                .keyboardShortcut("x", modifiers: .command)
            Button("Копировать") { forwardIfEditing(#selector(NSText.copy(_:))) { doc.copySelection() } }
                .keyboardShortcut("c", modifiers: .command)
            Button("Вставить") { forwardIfEditing(#selector(NSText.paste(_:))) { doc.paste() } }
                .keyboardShortcut("v", modifiers: .command)
            Button("Вставить из файла…") { doc.pasteFromFile() }
            Divider()
            Button("Выделить всё") { forwardIfEditing(#selector(NSText.selectAll(_:))) { doc.selectAll() } }
                .keyboardShortcut("a", modifiers: .command)
            Button("Обратить выделение") { doc.invertSelection() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(doc.selection == nil)
            Button("Удалить") { doc.deleteSelection() }
                .disabled(doc.selection == nil)
            Button("Снять выделение") { doc.commitSelection() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(doc.selection == nil)
            Divider()
            Toggle("Прозрачное выделение", isOn: $doc.transparentSelection)
        }
        CommandMenu("Изображение") {
            Button("Обрезать") { doc.crop() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(doc.selection == nil)
            Button("Изменить размер и наклон…") { doc.showResizeDialog = true }
                .keyboardShortcut("w", modifiers: .command)
            Divider()
            Button("Повернуть вправо на 90°") { doc.rotate(.right90) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Повернуть влево на 90°") { doc.rotate(.left90) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Повернуть на 180°") { doc.rotate(.half) }
            Button("Отразить по вертикали") { doc.flip(horizontal: false) }
            Button("Отразить по горизонтали") { doc.flip(horizontal: true) }
            Divider()
            Button("Обратить цвета") { doc.invertColors() }
                .keyboardShortcut("i", modifiers: [.command, .control])
            Divider()
            Button("Изменение цветов…") { doc.showColorEditor() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        CommandMenu("Инструменты") {
            ForEach([PaintTool.pencil, .fill, .text, .eraser, .picker, .magnifier, .brush, .shape, .selectRect, .selectFree]) { t in
                Button {
                    doc.tool = t
                } label: {
                    if doc.tool == t { Label(t.title, systemImage: "checkmark") } else { Text(t.title) }
                }
            }
        }
        CommandGroup(replacing: .toolbar) {
            Button("Увеличить") { doc.zoomIn() }
                .keyboardShortcut("=", modifiers: .command)
            Button("Уменьшить") { doc.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Масштаб 100%") { doc.zoom = 1 }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Toggle("Линейки", isOn: $doc.showRulers)
                .keyboardShortcut("r", modifiers: .command)
            Toggle("Линии сетки", isOn: $doc.showGrid)
                .keyboardShortcut("g", modifiers: .command)
            Toggle("Строка состояния", isOn: $doc.showStatusBar)
            Toggle("Инспектор", isOn: $doc.showInspector)
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
