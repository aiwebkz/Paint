import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var doc: PaintDocument

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ToolColumn(doc: doc)
                Divider()
                CanvasRepresentable(doc: doc)
                    .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                        handleDrop(providers)
                    }
            }
            if doc.showStatusBar {
                Divider()
                StatusBarView(doc: doc)
            }
        }
        .inspector(isPresented: $doc.showInspector) {
            InspectorView(doc: doc)
                .inspectorColumnWidth(min: 250, ideal: 280, max: 340)
        }
        .frame(minWidth: 980, minHeight: 560)
        .navigationTitle(doc.title)
        .navigationSubtitle("\(Int(doc.canvasSize.width)) × \(Int(doc.canvasSize.height)) пкс" + (doc.isDirty ? " — изменено" : ""))
        .toolbar { toolbarContent }
        .sheet(isPresented: $doc.showResizeDialog) {
            ResizeSheet(doc: doc)
        }
        .sheet(isPresented: $doc.showPropertiesDialog) {
            PropertiesSheet(doc: doc)
        }
    }

    // MARK: Тулбар окна

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { doc.undo() } label: { Label("Отменить", systemImage: "arrow.uturn.backward") }
                .disabled(!doc.canUndo)
                .help("Отменить (Cmd+Z)")
            Button { doc.redo() } label: { Label("Повторить", systemImage: "arrow.uturn.forward") }
                .disabled(!doc.canRedo)
                .help("Повторить (Cmd+Shift+Z)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { doc.showResizeDialog = true } label: { Label("Изменить размер", systemImage: "arrow.up.left.and.arrow.down.right") }
                .help("Изменение размеров и наклона (Cmd+W)")
            Menu {
                Button("Повернуть вправо на 90°") { doc.rotate(.right90) }
                Button("Повернуть влево на 90°") { doc.rotate(.left90) }
                Button("Повернуть на 180°") { doc.rotate(.half) }
                Divider()
                Button("Отразить по вертикали") { doc.flip(horizontal: false) }
                Button("Отразить по горизонтали") { doc.flip(horizontal: true) }
                Divider()
                Button("Обратить цвета") { doc.invertColors() }
            } label: {
                Label("Повернуть", systemImage: "rotate.right")
            }
            .help("Поворот и отражение")
            Button { doc.crop() } label: { Label("Обрезать", systemImage: "crop") }
                .disabled(doc.selection == nil)
                .help("Обрезать по выделению")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $doc.showGrid) { Label("Сетка", systemImage: "grid") }
                .help("Линии сетки (Cmd+G)")
            Toggle(isOn: $doc.showRulers) { Label("Линейки", systemImage: "ruler") }
                .help("Линейки (Cmd+R)")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItemGroup(placement: .primaryAction) {
            Button { doc.zoomOut() } label: { Label("Уменьшить", systemImage: "minus.magnifyingglass") }
                .help("Уменьшить (Cmd+−)")
            Menu {
                ForEach(PaintDocument.zoomLevels, id: \.self) { z in
                    Button(zoomTitle(z)) { doc.zoom = z }
                }
            } label: {
                Text(zoomTitle(doc.zoom)).monospacedDigit().frame(minWidth: 44)
            }
            .help("Масштаб")
            Button { doc.zoomIn() } label: { Label("Увеличить", systemImage: "plus.magnifyingglass") }
                .help("Увеличить (Cmd+=)")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: $doc.showInspector) { Label("Инспектор", systemImage: "sidebar.trailing") }
                .help("Показать или скрыть инспектор (Cmd+Option+I)")
        }
    }

    private func zoomTitle(_ z: CGFloat) -> String {
        let p = z * 100
        return (p == p.rounded() ? "\(Int(p))" : String(format: "%.1f", p)) + " %"
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let u = item as? URL { url = u }
            guard let fileURL = url else { return }
            Task { @MainActor in
                guard doc.confirmDiscardChanges() else { return }
                doc.open(url: fileURL)
            }
        }
        return true
    }
}
