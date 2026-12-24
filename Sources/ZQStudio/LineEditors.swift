import SwiftUI
import ZQCore

struct LineChange {
    var review: Review
    var line: ScriptLine
    var quote: Quotation?
}

struct TextAdjustment: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let anchor: LineChange
    @State private var text: String
    @State private var selection: TextSelection?
    @State private var ms = 400
    @State private var error: StudioError?
    @FocusState private var focus: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: StudioStore, anchor: LineChange) {
        self.store = store
        self.anchor = anchor
        _text = State(initialValue: anchor.line.markup)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(t(.editLine)).font(.headline)
            TextEditor(text: $text, selection: $selection)
                .font(.system(size: 16)).focused($focus)
                .scrollContentBackground(.hidden).padding(8).frame(height: 94)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.hairline))
            HStack {
                Picker(t(.pause), selection: $ms) {
                    ForEach([200, 300, 400, 500, 600, 800, 1000, 1500, 2000], id: \.self) { value in
                        Text(t.seconds(value, minimumFractionDigits: 1)).tag(value)
                    }
                }.fixedSize()
                Button { insertPause() } label: { FlatLabel(t(.insertPause), "pause.circle") }
                Spacer()
            }
            if let error { Text(error.message(in: t)).foregroundStyle(.orange) }
            HStack {
                Text(t(.editNotice)).foregroundStyle(.secondary)
                Spacer()
                Button(t(.cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t(.save)) { save() }.keyboardShortcut(.defaultAction)
                    .disabled(text.trimmed.isEmpty || text == anchor.line.markup)
            }
        }.padding(18).frame(width: 480)
            .onAppear {
                focus = true
                selection = TextSelection(insertionPoint: text.endIndex)
            }
    }

    private func insertPause() {
        let insertion: String.Index
        if let selection, case .selection(let range) = selection.indices {
            insertion = range.upperBound
        } else { insertion = text.endIndex }
        let marker = "[pause=\(ms)]"
        let offset = text.distance(from: text.startIndex, to: insertion) + marker.count
        text.insert(contentsOf: marker, at: insertion)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: min(text.count, offset)))
        focus = true
    }

    private func save() {
        do {
            let lines = try Script.parse(text)
            guard lines.count == 1, let only = lines.first else {
                error = StudioError("invalid_script", StudioMessage(.oneLineOnly))
                return
            }
            store.updateLine(anchor, parts: only.parts) { dismiss() }
        } catch { self.error = StudioError.describe(error) }
    }
}

struct PauseAdjustment: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let anchor: LineChange
    let index: Int
    @State private var ms: Int
    @Environment(\.dismiss) private var dismiss

    init(store: StudioStore, anchor: LineChange, index: Int) {
        self.store = store
        self.anchor = anchor
        self.index = index
        _ms = State(initialValue: anchor.line.parts[index].pauseMs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(t(.adjustPause)).font(.headline)
                Spacer()
                Button(t(.revert)) { ms = anchor.line.parts[index].pauseMs }.buttonStyle(.link)
            }
            HStack {
                Button { ms = max(100, ms - 100) } label: { Image(systemName: "minus") }
                    .disabled(ms <= 100).accessibilityLabel(t(.subtractPause))
                Text(t.seconds(ms)).font(.title3.monospacedDigit()).frame(width: 90)
                Button { ms = min(5000, ms + 100) } label: { Image(systemName: "plus") }
                    .disabled(ms >= 5000).accessibilityLabel(t(.addPause))
                Spacer()
                Button(t(.remove), role: .destructive) { apply(0) }
            }
            Slider(value: Binding(get: { Double(ms) }, set: { ms = Int($0.rounded()) }), in: 100...5000, step: 100)
                .accessibilityLabel(t(.pauseLength))
            HStack {
                Spacer()
                Button(t(.cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t(.save)) { apply(ms) }.keyboardShortcut(.defaultAction)
                    .disabled(ms == anchor.line.parts[index].pauseMs)
            }
        }
        .padding(18).frame(width: 306)
    }

    private func apply(_ value: Int) {
        var parts = anchor.line.parts
        parts[index].pauseMs = value
        if value == 0 && index + 1 < parts.count {
            let next = parts.remove(at: index+1)
            parts[index].text += next.text
            parts[index].pauseMs = next.pauseMs
        }
        store.updateLine(anchor, parts: parts) { dismiss() }
    }
}

struct AnnotationEditor: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let anchor: LineChange
    @State private var bodyText = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlatLabel(t(.comments), "bubble.left").font(.headline)
            Text(anchor.quote?.text ?? anchor.line.text).lineLimit(3)
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background(.yellow.opacity(0.26), in: RoundedRectangle(cornerRadius: 4))
            TextField(t(.commentHint), text: $bodyText, axis: .vertical)
                .lineLimit(2...6).focused($focus)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            HStack {
                Text(t(.commentLocal)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(t(.cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t(.saveComment)) {
                    let note = bodyText
                    store.perform({ studio in
                        try studio.annotate(anchor.review.id, lineId: anchor.line.id,
                                            quote: anchor.quote?.text, offset: anchor.quote?.offset, body: note,
                                            expected: anchor.review.change)
                    }) { _ in dismiss() }
                }.disabled(bodyText.trimmed.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 380).onAppear { focus = true }
    }
}

extension StudioStore {
    func updateLine(_ anchor: LineChange, parts: [Part], after: @escaping () -> Void) {
        let updated = anchor.review.script.map { line in
            line.id == anchor.line.id ? ScriptLine(id: line.id, parts: parts) : line
        }
        perform({ try $0.editScript(anchor.review.id, lines: updated, expected: anchor.review.change) }) { _ in after() }
    }
}

struct CommentList: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let review: Review

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: t(.comments), subtitle: t(.commentStatus))
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(review.comments.reversed()) { item in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(item.onDraft == true ? t(.draftVersion, item.version) : "V\(item.version)")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(item.quote).lineLimit(1)
                                    .background(item.resolved ? .clear : Color.yellow.opacity(0.25))
                                Spacer()
                                Button(item.resolved ? t(.reopen) : t(.resolve)) {
                                    store.perform {
                                        try $0.resolveComment(review.id, commentId: item.id,
                                                              resolved: !item.resolved, expected: review.change)
                                    }
                                }.buttonStyle(.link)
                            }
                            Text(item.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(item.resolved ? .secondary : .primary)
                            Divider()
                        }
                    }
                }
            }.frame(maxHeight: 290)
        }.padding(18).frame(width: 390)
    }
}
