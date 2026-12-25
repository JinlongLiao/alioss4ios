// Copyright 2026 jinlongliao
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
import AppKit
import SwiftUI

/// 文件行和网格卡片使用同一块 AppKit 命中区域。行尾菜单由 SwiftUI 单独处理。
struct MacFileDragArea: NSViewRepresentable {
    let item: StorageObject
    let generation: UUID
    let openItem: () -> Void
    let moveFile: (Data, UUID) -> Bool
    let uploadFiles: ([URL]) -> Bool
    let highlight: (Bool) -> Void

    func makeNSView(context: Context) -> MacFileDragView {
        MacFileDragView(frame: .zero)
    }

    func updateNSView(_ view: MacFileDragView, context: Context) {
        view.area = self
    }
}

/// 单击在松手时执行。越过拖动阈值后交给系统拖放，会话结束或取消均不再触发预览。
final class MacFileDragView: NSView, NSDraggingSource {
    private static let localType = NSPasteboard.PasteboardType("io.github.jinlongliao.alioss4ios.local-file")
    private var mouseOrigin: NSPoint?
    /// 拖放期间保留源快照，剪贴板只携带类型标志，不向其他应用暴露对象路径。
    private var source: (id: Data, generation: UUID)?
    var area: MacFileDragArea? {
        didSet {
            if oldValue?.generation != area?.generation || oldValue?.item.id != area?.item.id {
                mouseOrigin = nil
                unregisterDraggedTypes()
                if area?.item.isDirectory == true {
                    registerForDraggedTypes([Self.localType, .fileURL])
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseOrigin = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseOrigin = nil }
        guard mouseOrigin != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        area?.openItem()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mouseOrigin, let area else { return }
        let point = event.locationInWindow
        guard hypot(point.x - mouseOrigin.x, point.y - mouseOrigin.y) >= 4 else { return }
        self.mouseOrigin = nil
        guard !area.item.isDirectory else { return }

        source = (area.item.id, area.generation)
        let marker = NSPasteboardItem()
        marker.setString("file", forType: Self.localType)
        let drag = NSDraggingItem(pasteboardWriter: marker)
        let icon = NSWorkspace.shared.icon(for: .data)
        let position = convert(point, from: nil)
        drag.setDraggingFrame(NSRect(x: position.x - 20, y: position.y - 20, width: 40, height: 40), contents: icon)
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        source = nil
    }

    /// 只接受当前目录的应用内拖动，或 Finder 提供的本地文件 URL。
    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let area, area.item.isDirectory else { return [] }
        if let view = sender.draggingSource as? MacFileDragView {
            return view.source?.generation == area.generation ? .move : []
        }
        return sender.draggingPasteboard.availableType(from: [.fileURL]) == nil ? [] : .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = dropOperation(sender)
        area?.highlight(!operation.isEmpty)
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        area?.highlight(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { area?.highlight(false) }
        guard let area, !dropOperation(sender).isEmpty else { return false }
        if let view = sender.draggingSource as? MacFileDragView, let source = view.source {
            return area.moveFile(source.id, source.generation)
        }
        let files = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return !files.isEmpty && area.uploadFiles(files)
    }
}
#endif
