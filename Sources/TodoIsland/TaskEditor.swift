import AppKit
import SwiftUI

struct TaskEditor: NSViewRepresentable {
    @Binding var title: String
    @Binding var notes: String
    let commit: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let view = TaskTextView(frame: .zero)
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.setAccessibilityLabel("提醒事项标题和备注")
        view.configure(title: title, notes: notes)
        view.changed = { title = $0; notes = $1 }
        view.commit = commit
        scroll.documentView = view
        return scroll
    }

    // AppKit owns the draft and selection until the editing row goes away.
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

final class TaskTextView: NSTextView {
    var changed: ((String, String) -> Void)?
    var commit: (() -> Void)?
    // A paragraph break distinguishes the field boundary from Shift-Return inside either field.
    private static let boundary = "\u{2029}"
    private var split: NSRange { (string as NSString).range(of: Self.boundary) }

    func configure(title: String, notes: String) {
        string = title + Self.boundary + notes
        styleText()
        setSelectedRange(NSRange(location: 0, length: title.utf16.count))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        let text = string as NSString
        let range = split
        if range.location == NSNotFound {
            changed?(string, "")
        } else {
            changed?(text.substring(to: range.location), text.substring(from: NSMaxRange(range)))
        }
        if !hasMarkedText() { styleText() }
    }

    private func styleText() {
        guard let storage = textStorage else { return }
        let start = split.location == NSNotFound ? storage.length : NSMaxRange(split)
        storage.beginEditing()
        storage.setAttributes([.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white],
                              range: NSRange(location: 0, length: start))
        storage.setAttributes([.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white],
                              range: NSRange(location: start, length: storage.length - start))
        storage.endEditing()
    }

    override func insertText(_ value: Any, replacementRange: NSRange) {
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        let boundary = split
        if boundary.location != NSNotFound, NSLocationInRange(boundary.location, range),
           var text = (value as? NSAttributedString)?.string ?? value as? String,
           let newline = text.firstIndex(where: \.isNewline) {
            text.replaceSubrange(newline...newline, with: Self.boundary)
            super.insertText(text, replacementRange: range)
        } else {
            super.insertText(value, replacementRange: replacementRange)
        }
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string || type.rawValue == "NSStringPboardType" else { return false }
        var selection = (string as NSString).substring(with: selectedRange())
        if selection.hasSuffix(Self.boundary) && string.hasSuffix(Self.boundary) { selection.removeLast() }
        return pasteboard.setString(selection.replacingOccurrences(of: Self.boundary, with: "\n"), forType: .string)
    }

    override func insertTab(_ sender: Any?) {
        if split.location == NSNotFound {
            insertText(Self.boundary, replacementRange: NSRange(location: string.utf16.count, length: 0))
            return
        }
        let start = selectedRange().location <= split.location ? NSMaxRange(split) : 0
        let range = NSRange(location: start, length: 0)
        setSelectedRange(range)
        scrollRangeToVisible(range)
    }

    override func insertBacktab(_ sender: Any?) { insertTab(sender) }
    override func insertNewline(_ sender: Any?) { commit?() }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        commit?()
        return true
    }
}
