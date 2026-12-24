import SwiftUI
import ZQCore

struct Candidates: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let review: Review
    let voices: [Voice]
    let selected: Voice?
    let busy: Bool
    let historical: Bool
    @Binding var expanded: Bool

    var body: some View {
        if let selected, historical || (!expanded && review.latest != nil) {
            HStack(spacing: 14) {
                VoiceOrb(index: selected.color, size: 51).equatable()
                Text(selected.name).font(.title2.bold()).lineLimit(1)
                Text(selected.tags).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                save(selected, compact: true)
                Spacer()
                if !historical {
                    Button { expanded = true } label: { FlatLabel(t(.changeVoice), "chevron.down") }
                        .controlSize(.large).disabled(busy)
                }
            }
            Divider()
        } else if !voices.isEmpty {
            HStack(spacing: 14) {
                SectionLabel(title: t(.chooseVoice))
                if voices.count > 1, Set(voices.map(\.transcript)).count == 1 {
                    Text(t(.sameLine)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Qwen3-TTS · VoiceDesign").foregroundStyle(.secondary)
                if let selected { save(selected, compact: false) }
                if expanded && review.latest != nil {
                    Button(t(.collapse)) { expanded = false }.buttonStyle(.link)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: min(3, max(1, voices.count))),
                      alignment: .leading, spacing: 12) {
                ForEach(Array(voices.enumerated()), id: \.element.id) { index, item in
                    VoiceCard(player: store.player, voice: item, index: index,
                              selected: selected?.id == item.id, busy: busy) {
                        store.choose(item, in: review)
                    }
                }
            }
        } else if !busy {
            ContentUnavailableView {
                Label(t(.noCandidates), systemImage: "waveform")
            } description: {
                Text(t(.newCandidates))
            } actions: {
                Button(t(.openLibrary)) { store.page = .library }
            }
        }
    }

    private func save(_ voice: Voice, compact: Bool) -> some View {
        Button {
            if voice.saved {
                store.libraryID = voice.id
                store.query = ""
                store.page = .library
            } else {
                store.perform { try $0.editVoice(voice.id, saved: true) }
            }
        } label: {
            if compact { Image(systemName: voice.saved ? "bookmark.fill" : "bookmark").foregroundStyle(Color.brand) }
            else { FlatLabel(voice.saved ? t(.savedVoice) : t(.saveVoice), voice.saved ? "bookmark.fill" : "bookmark") }
        }
        .buttonStyle(.plain)
        .font(compact ? .title3 : .body)
        .padding(.horizontal, compact ? 3 : 10).padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(compact ? .clear : Color.hairline))
        .help(voice.saved ? t(.showVoice) : t(.saveVoice))
        .accessibilityLabel(voice.saved ? t(.showVoice) : t(.saveVoice))
    }
}

private struct VoiceCard: View {
    @Environment(\.studioLanguage) private var t
    let player: Player
    let voice: Voice
    let index: Int
    let selected: Bool
    let busy: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 9) {
            Button(action: action) {
                HStack(spacing: 11) {
                    VoiceOrb(index: voice.color, size: 82).equatable()
                    VStack(alignment: .leading, spacing: 7) {
                        let letter = String(UnicodeScalar(65 + index) ?? " ")
                        Text(letter + "  " + voice.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(voice.tags.isEmpty ? voice.description : voice.tags).lineLimit(2).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    VStack {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 19))
                            .foregroundStyle(selected ? Color.brand : .secondary)
                        Spacer()
                    }
                }
                .frame(height: 84)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(busy)
            .help(voice.description)
            .accessibilityLabel(t(.chooseNamedVoice, voice.name) + " " + voice.tags)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            SamplePlayer(player: player, clip: voice.sample, name: voice.name).help(voice.transcript)
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(Color.brand.opacity(selected ? 0.095 : hover ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? Color.brand : .hairline,
                                                                 lineWidth: selected ? 1.35 : 0.85))
        .onHover { hover = $0 }
    }
}
