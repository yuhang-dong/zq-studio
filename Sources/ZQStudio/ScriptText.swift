import AppKit
import SwiftUI
import ZQCore

struct Quotation: Equatable {
    var text: String
    var offset: Int
}

/// NSTextView gives native text selection, keyboard navigation and copy. Each
/// pause occupies one attachment character which is excluded from quotes.
struct ScriptText: NSViewRepresentable {
    @Environment(\.studioLanguage) private var t
    var line: ScriptLine
    var annotations: [Annotation]
    var onQuote: (Quotation?) -> Void
    var onPause: ((Int) -> Void)?
    var onFocus: () -> Void
    @Environment(\.colorScheme) private var scheme

    init(line: ScriptLine, annotations: [Annotation], onQuote: @escaping (Quotation?) -> Void,
         onPause: ((Int) -> Void)?, onFocus: @escaping () -> Void) {
        self.line = line
        self.annotations = annotations
        self.onQuote = onQuote
        self.onPause = onPause
        self.onFocus = onFocus
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, let container = nsView.textContainer,
              let layout = nsView.layoutManager else { return nil }
        container.containerSize = NSSize(width: max(1, width), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(26, ceil(layout.usedRect(for: container).height) + 2))
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.source = self
        let key = ContentKey(language: t, line: line, comments: annotations, dark: scheme == .dark, editable: onPause != nil)
        guard coordinator.key != key else { return }
        coordinator.key = key
        let rich = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.minimumLineHeight = 24
        let font = NSFont.systemFont(ofSize: 17, weight: .medium)
        let marks = annotations.compactMap { note -> NSRange? in
            guard !note.resolved, note.offset >= 0, note.offset < line.text.count,
                  line.text.dropFirst(note.offset).hasPrefix(note.quote) else { return nil }
            let start = line.text.index(line.text.startIndex, offsetBy: note.offset)
            let end = line.text.index(start, offsetBy: note.quote.count)
            return NSRange(start..<end, in: line.text)
        }
        var plainIndex = 0
        coordinator.attachments = []
        for (i, part) in line.parts.enumerated() {
            let begin = rich.length
            rich.append(NSAttributedString(string: part.text, attributes: [
                .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
            ]))
            let section = NSRange(location: plainIndex, length: part.text.utf16.count)
            for mark in marks {
                let overlap = NSIntersectionRange(mark, section)
                if overlap.length > 0 {
                    rich.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.36),
                                      range: NSRange(location: begin + overlap.location - plainIndex, length: overlap.length))
                }
            }
            plainIndex += part.text.utf16.count
            if part.pauseMs > 0 {
                let attachment = NSTextAttachment()
                attachment.image = Self.pauseImage(label: "Ⅱ  " + t.seconds(part.pauseMs), dark: scheme == .dark)
                attachment.bounds = NSRect(x: 0, y: -5, width: 67, height: 23)
                let position = rich.length
                rich.append(NSAttributedString(attachment: attachment))
                coordinator.attachments.append(position)
                if onPause != nil {
                    rich.addAttribute(.link, value: "pause-\(i)", range: NSRange(location: position, length: 1))
                }
            }
        }
        view.delegate = nil
        view.textStorage?.setAttributedString(rich)
        view.setAccessibilityLabel(line.parts.map { $0.text + ($0.pauseMs > 0 ? t(.pauseSpoken, $0.pauseMs) : "") }.joined())
        view.delegate = coordinator
        view.invalidateIntrinsicContentSize()
    }

    private static func pauseImage(label: String, dark: Bool) -> NSImage {
        let size = NSSize(width: 67, height: 23)
        return NSImage(size: size, flipped: false) { rect in
            let color = dark ? NSColor(red: 0.48, green: 0.68, blue: 1, alpha: 1)
                             : NSColor(red: 0.05, green: 0.28, blue: 0.98, alpha: 1)
            color.withAlphaComponent(dark ? 0.20 : 0.11).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 0.4), xRadius: 6, yRadius: 6).fill()
            let text = NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color
            ])
            let measured = text.size()
            text.draw(at: NSPoint(x: (rect.width-measured.width)/2, y: (rect.height-measured.height)/2))
            return true
        }
    }

    struct ContentKey: Equatable {
        var language: AppLanguage
        var line: ScriptLine
        var comments: [Annotation]
        var dark: Bool
        var editable: Bool
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var source: ScriptText
        var key: ContentKey?
        var attachments: [Int] = []
        init(_ source: ScriptText) { self.source = source }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let index = attachments.firstIndex(of: charIndex) else { return false }
            source.onFocus()
            source.onPause?(index)
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, view.window?.firstResponder === view else { return }
            let selected = view.selectedRange()
            source.onFocus()
            guard selected.length > 0 else { source.onQuote(nil); return }
            func plain(_ offset: Int) -> Int { offset - attachments.filter { $0 < offset }.count }
            let lo = plain(selected.location), hi = plain(NSMaxRange(selected))
            let text = source.line.text
            guard hi > lo, let range = Range(NSRange(location: lo, length: hi-lo), in: text) else {
                source.onQuote(nil)
                return
            }
            source.onQuote(Quotation(text: String(text[range]), offset: text.distance(from: text.startIndex, to: range.lowerBound)))
        }
    }
}
