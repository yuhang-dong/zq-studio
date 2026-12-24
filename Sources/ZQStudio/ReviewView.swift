import SwiftUI
import ZQCore

struct ReviewView: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let review: Review
    @State private var expanded = false
    @State private var focused: UUID?
    @State private var quotation: Quotation?
    @State private var editing: EditRequest?
    @State private var comments = false

    private var player: Player { store.player }
    private var busy: Bool { store.currentJob?.state.active == true }
    private var historical: Bool { store.comparison != nil }
    private var take: Take? {
        review.takes.first { $0.number == store.comparison } ?? review.latest
    }
    private var lines: [ScriptLine] { historical ? take?.readings.map(\.line) ?? [] : review.script }
    private var selected: Voice? {
        let id = historical ? take?.voiceId : review.selectedVoiceId
        return store.state.candidates.first { $0.id == id }
    }
    private var currentLine: ScriptLine? { lines.first { $0.id == focused } ?? lines.first }

    private enum EditKind { case script, pause(Int), comment }
    private struct EditRequest: Identifiable {
        var id: UUID { anchor.line.id }
        let kind: EditKind
        let anchor: LineChange
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Candidates(store: store, review: review, voices: store.state.candidates, selected: selected,
                               busy: busy, historical: historical, expanded: $expanded)
                    if let job = store.currentJob, job.state.active || job.state == .failed {
                        JobBanner(store: store, job: job)
                    }
                    scriptHeader.padding(.top, review.latest == nil || expanded ? 11 : 3)
                    scriptRows
                }.padding(.horizontal, 31).padding(.vertical, 20)
            }
            status
            if let take, let voice = store.state.candidates.first(where: { $0.id == take.voiceId }) {
                Divider()
                TransportBar(store: store, take: take, voice: voice)
            }
        }
        .onChange(of: store.comparison) { _, _ in clearFocus() }
        .onChange(of: review.version) { _, _ in
            expanded = false
            store.comparison = nil
            clearFocus()
        }
    }

    private func clearFocus() {
        player.stop()
        focused = nil
        quotation = nil
        editing = nil
    }

    private var scriptHeader: some View {
        HStack(spacing: 15) {
            SectionLabel(title: t(.script))
            if let take {
                Menu {
                    Button(t(.currentScript, review.version)) { store.comparison = nil }
                    ForEach(review.takes.reversed()) { old in
                        Button(t(.listenVersion, old.number) + (old.confirmedAt != nil ? t(.confirmedSuffix) : "")) {
                            store.comparison = old.number
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("V\(take.number)").monospacedDigit()
                        Image(systemName: "chevron.down").font(.caption)
                    }.padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(t(.versions))
            }
            Spacer()
            if !review.comments.isEmpty {
                Button { comments = true } label: {
                    FlatLabel(t(.unresolved, review.comments.filter { !$0.resolved }.count), "bubble.left.and.bubble.right")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .popover(isPresented: $comments) { CommentList(store: store, review: review) }
            }
            if historical {
                Button(t(.backToCurrent)) { store.comparison = nil }.buttonStyle(.link)
            } else if let line = currentLine {
                Button { edit(line, .script) } label: { FlatLabel(t(.edit), "pencil") }
                    .buttonStyle(.plain).disabled(busy)
                Divider().frame(height: 16)
                Button { edit(line, .comment) } label: { FlatLabel(t(.addComment), "bubble.left") }
                    .buttonStyle(.plain)
            }
        }.frame(minHeight: 29)
    }

    private var scriptRows: some View {
        let readings = take?.readings ?? []
        let previous = take.flatMap { current in review.takes.first { $0.number == current.number - 1 } }
        let data = lines.map { line -> (ScriptLine, Reading?, Reading?, Double?) in
            let reading = readings.first { $0.line.id == line.id }
            let earlier = previous?.readings.first { $0.line.id == line.id }
            let start = reading.map { item in readings.prefix { $0.line.id != item.line.id }.reduce(0.0) { $0 + $1.audio.duration } }
            return (line, reading, earlier, start)
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(data, id: \.0.id) { line, reading, earlier, start in
                if line.id != lines.first?.id { Divider().padding(.horizontal, 5) }
                lineView(line, reading: reading, previous: earlier, start: start)
                    .popover(isPresented: Binding(get: { editing?.id == line.id }, set: { if !$0 { editing = nil } })) {
                        if let edit = editing, edit.id == line.id {
                            switch edit.kind {
                            case .script: TextAdjustment(store: store, anchor: edit.anchor)
                            case .pause(let i): PauseAdjustment(store: store, anchor: edit.anchor, index: i)
                            case .comment: AnnotationEditor(store: store, anchor: edit.anchor)
                            }
                        }
                    }
            }
        }
    }

    private func edit(_ line: ScriptLine, _ kind: EditKind) {
        let anchor = LineChange(review: review, line: line, quote: focused == line.id ? quotation : nil)
        focused = line.id
        editing = EditRequest(kind: kind, anchor: anchor)
    }

    private func lineView(_ line: ScriptLine, reading: Reading?, previous: Reading?, start: Double?) -> some View {
        let stale = !historical && take != nil && review.currentReading(line) == nil
        let changed = previous != nil && previous?.audio.id != reading?.audio.id
        let highlighted = focused == line.id && !historical
        let notes = review.comments.filter { item in
            item.version == (take?.number ?? 0) && item.lineId == line.id && (item.source == nil || item.source == line)
                && (!historical || item.onDraft != true)
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 14) {
                PlayButton(player: player, clip: stale ? nil : reading?.audio, size: 23, name: t(.thisLine))
                Text(start.map(clockText) ?? "– – : – –").monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
                ScriptText(line: line, annotations: notes, onQuote: { selection in
                    if !historical { focused = line.id; quotation = selection }
                }, onPause: historical || busy ? nil : { index in edit(line, .pause(index)) },
                onFocus: {
                    if focused != line.id { focused = line.id; quotation = nil }
                })
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                if stale { FlatLabel(t(.needsUpdate), "circle.fill").font(.callout).foregroundStyle(.orange) }
                if !historical {
                    Button { edit(line, .comment) } label: {
                        Image(systemName: notes.contains(where: { !$0.resolved }) ? "bubble.left.fill" : "bubble.left")
                            .foregroundStyle(notes.contains(where: { !$0.resolved }) ? Color.orange : .secondary)
                    }.buttonStyle(.plain).accessibilityLabel(t(.commentOnLine)).help(t(.commentSelection))
                    Menu {
                        Button(t(.editText)) { edit(line, .script) }.disabled(busy)
                        Button(t(.renderLine)) { store.render(review, line: line.id) }
                            .disabled(busy || selected == nil)
                        if let reading {
                            Button(t(.revertLine)) {
                                store.updateLine(LineChange(review: review, line: line), parts: reading.line.parts) {}
                            }.disabled(busy || reading.line == line)
                            Button(t(.exportLine)) { store.export(reading.audio, filename: t(.lineFile, review.version)) }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden).accessibilityLabel(t(.lineOptions))
                }
            }
            if stale || changed {
                HStack(spacing: 15) {
                    if stale {
                        if let reading { compare(t(.original), reading.audio) }
                        if let reading, reading.line != line {
                            Button(t(.revert)) {
                                store.updateLine(LineChange(review: review, line: line), parts: reading.line.parts) {}
                            }.buttonStyle(.link).disabled(busy)
                        }
                        Button(t(.updateTake)) { store.render(review) }
                            .buttonStyle(.borderedProminent).disabled(busy || selected == nil)
                    } else if let previous, let reading {
                        Text(t(.compare)).foregroundStyle(.secondary)
                        compare(t(.original), previous.audio)
                        compare(t(.newVersion), reading.audio)
                    }
                }.padding(.leading, 103)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 13)
        .background(Color.brand.opacity(stale ? 0.08 : highlighted ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .leading) {
            if highlighted || changed { RoundedRectangle(cornerRadius: 2).fill(Color.brand).frame(width: 2.4).padding(.vertical, 5) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if focused != line.id { quotation = nil; focused = line.id } }
    }

    private func compare(_ label: String, _ clip: Clip) -> some View {
        Button { player.toggle(clip) } label: {
            FlatLabel(label, player.clip?.id == clip.id && player.playing ? "pause.fill" : "play.fill")
        }.controlSize(.small)
    }

    @ViewBuilder private var status: some View {
        if historical {
            HStack {
                FlatLabel(t(.historyNotice), "clock.arrow.circlepath")
                Spacer()
                Button(t(.backToCurrent)) { store.comparison = nil }.buttonStyle(.link)
            }.padding(.horizontal, 30).padding(.vertical, 12)
        } else if review.stale, !busy {
            HStack {
                if review.latest != nil {
                    FlatLabel(t(.pendingNotice), "info.circle")
                } else if selected == nil {
                    FlatLabel(t(.selectFirst), "headphones")
                } else {
                    Text(t(.willRead, selected?.name ?? ""))
                }
                Spacer()
                Button { store.render(review) } label: {
                    FlatLabel(review.latest == nil ? t(.generate) : t(.updateTake), "waveform")
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(selected == nil)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 30).padding(.vertical, 12)
        }
    }
}

private struct JobBanner: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let job: Job
    var body: some View {
        HStack(spacing: 12) {
            if let error = job.failure {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(error.message(in: t))
                if let suggestion = error.suggestion(in: t) { Text(suggestion).foregroundStyle(.secondary) }
            } else {
                ProgressView().controlSize(.small)
                Text(job.detail(in: t))
                if job.progress > 0 { ProgressView(value: job.progress).frame(maxWidth: 170) }
                Spacer()
                Button(t(.cancel)) { store.control(job, .cancel) }.disabled(job.state == .cancelling)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct TransportBar: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let take: Take
    let voice: Voice
    private var player: Player { store.player }
    var body: some View {
        HStack(spacing: 15) {
            Button { player.seek(0, in: take.audio) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(.plain).accessibilityLabel(t(.rewind))
            PlayButton(player: player, clip: take.audio, size: 40, prominent: true, name: t(.fullTake))
                .keyboardShortcut(.space, modifiers: [])
            Divider().frame(height: 21)
            HStack(spacing: 8) {
                VoiceOrb(index: voice.color, size: 36).equatable()
                Text(voice.name).fontWeight(.medium).lineLimit(1).frame(maxWidth: 85, alignment: .leading)
            }.fixedSize(horizontal: true, vertical: false)
            Waveform(player: player, clip: take.audio, tall: true)
            let current = player.clip?.id == take.audio.id ? player.time : 0
            Text(clockText(current) + " / " + clockText(take.audio.duration)).monospacedDigit()
            Divider().frame(height: 21)
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Button("\(value.formatted())×") { player.rate = Float(value) }
                }
            } label: { Text("\(player.rate.formatted())×") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(t(.speed))
            Button { player.muted.toggle() } label: {
                Image(systemName: player.muted ? "speaker.slash" : "speaker.wave.2")
            }.buttonStyle(.plain).accessibilityLabel(player.muted ? t(.unmute) : t(.mute))
            Button { store.export(take.audio, filename: "\(voice.name)-V\(take.number)") } label: {
                Image(systemName: "square.and.arrow.up")
            }.buttonStyle(.plain).accessibilityLabel(t(.exportPreview)).help(t(.exportVersion, take.number))
        }
        .padding(.horizontal, 30).frame(height: 76)
    }
}
