import SwiftUI
import ZQCore

struct LibraryView: View {
    @Environment(\.studioLanguage) private var t
    @Bindable var store: StudioStore
    @State private var favorites = false
    @State private var alphabetical = false
    private var filtered: [Voice] {
        let query = store.query.trimmed
        let list = store.state.voices.filter { voice in
            (!favorites || voice.favorite) && (query.isEmpty ||
                [voice.name, voice.description, voice.tags].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
        return alphabetical ? list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : list
    }

    var body: some View {
        let voices = filtered
        let selected = voices.first { $0.id == store.libraryID } ?? voices.first
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack {
                    Picker(t(.filterVoices), selection: $favorites) {
                        Text(t(.allVoices, store.state.voices.count)).tag(false)
                        Text(t(.favorites, store.state.voices.filter(\.favorite).count)).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 216).controlSize(.large)
                    Spacer()
                    Menu {
                        Picker(t(.sort), selection: $alphabetical) {
                            Text(t(.recent)).tag(false)
                            Text(t(.byName)).tag(true)
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(t(.sort))
                }.padding(.horizontal, 21).padding(.top, 20)
                if voices.isEmpty {
                    Spacer()
                    Text(store.state.voices.isEmpty ? t(.noSavedVoices) : t(.noVoiceMatches)).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(voices) { voice in
                                row(voice, selected: selected?.id == voice.id)
                            }
                        }.padding(.horizontal, 13)
                    }
                }
            }.frame(minWidth: 308, idealWidth: 347, maxWidth: 384, maxHeight: .infinity)
            Divider()
            if let selected {
                VoiceDetails(store: store, voice: selected).id(selected.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(t(.library), systemImage: "bookmark")
                } description: {
                    Text(store.state.voices.isEmpty ? t(.libraryHint) : t(.otherQuery))
                }
            }
        }
    }

    private func row(_ voice: Voice, selected: Bool) -> some View {
        HStack(spacing: 14) {
            Button { store.libraryID = voice.id } label: {
                HStack(spacing: 12) {
                    VoiceOrb(index: voice.color, size: 61).equatable()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(voice.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Text(voice.tags.isEmpty ? voice.description : voice.tags).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
            Button { store.perform { try $0.editVoice(voice.id, favorite: !voice.favorite) } } label: {
                Image(systemName: voice.favorite ? "star.fill" : "star").font(.title3)
                    .foregroundStyle(voice.favorite ? Color.orange : .secondary)
            }.buttonStyle(.plain).accessibilityLabel(t(voice.favorite ? .unfavorite : .favorite, voice.name))
            PlayButton(player: store.player, clip: voice.sample, size: 30, name: voice.name)
        }
        .padding(.horizontal, 13).frame(height: 84)
        .background(selected ? Color.brand.opacity(0.105) : .clear, in: RoundedRectangle(cornerRadius: 11))
        .overlay(alignment: .bottom) { if !selected { Divider().padding(.horizontal, 9) } }
    }
}

private struct VoiceDetails: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    let voice: Voice
    @State private var renaming = false
    @State private var newName = ""
    @State private var removing = false
    @State private var draft = ""
    @State private var previewText = ""
    @State private var previewId: UUID?
    @State private var previewClip: Clip?
    @State private var submitting = false

    private var job: Job? { store.state.jobs.first { $0.id == previewId } }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    heading
                    Divider()
                    SectionLabel(title: t(.voiceDescription))
                    Text(voice.description).font(.system(size: 16)).lineSpacing(5).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().padding(.vertical, 4)
                    SectionLabel(title: t(.sampleText))
                    TextField(t(.enterSample), text: $draft, axis: .vertical)
                        .lineLimit(1...4).font(.system(size: 16)).textFieldStyle(.plain)
                        .padding(12).background(.background, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline))
                        .disabled(job?.state.active == true || submitting)
                    if let output = previewClip, previewText == draft.trimmed {
                        SamplePlayer(player: store.player, clip: output, name: t(.newSample))
                    } else if draft.trimmed == voice.transcript {
                        SamplePlayer(player: store.player, clip: voice.sample, name: t(.originalSample))
                    }
                    HStack {
                        if let job, job.state.active {
                            ProgressView().controlSize(.small)
                            Text(job.detail(in: t)).foregroundStyle(.secondary)
                            Spacer()
                            Button(t(.cancel)) { store.control(job, .cancel) }
                        } else {
                            if let error = job?.failure { Text(error.message(in: t)).foregroundStyle(.orange) }
                            Spacer()
                            Button { generate() } label: { FlatLabel(t(.previewAgain), "arrow.triangle.2.circlepath") }
                                .buttonStyle(.plain).foregroundStyle(Color.brand)
                                .disabled(draft.trimmed.isEmpty || submitting)
                        }
                    }
                }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let review = store.state.review {
                Divider()
                HStack {
                    Spacer()
                    Button(t(.useVoice)) { store.choose(voice, in: review) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(store.currentJob?.state.active == true)
                }.padding(.horizontal, 25).padding(.vertical, 17)
            }
        }
        .onAppear { draft = voice.transcript }
        .onChange(of: job?.output?.id) { _, _ in
            if let output = job?.output { previewClip = output }
        }
        .alert(t(.renameVoice), isPresented: $renaming) {
            TextField(t(.voiceName), text: $newName)
            Button(t(.cancel), role: .cancel) {}
            Button(t(.save)) {
                let name = newName
                store.perform { try $0.editVoice(voice.id, name: name) }
            }.disabled(newName.trimmed.isEmpty)
        }
        .confirmationDialog(t(.removeNamedVoice, voice.name), isPresented: $removing, titleVisibility: .visible) {
            Button(t(.remove), role: .destructive) {
                store.player.stop()
                store.perform { try $0.editVoice(voice.id, saved: false) }
            }
        } message: { Text(t(.keepAudio)) }
    }

    private var heading: some View {
        HStack(spacing: 18) {
            VoiceOrb(index: voice.color, size: 114).equatable()
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(voice.name).font(.system(size: 27, weight: .bold)).lineLimit(2)
                    Button { newName = voice.name; renaming = true } label: { Image(systemName: "pencil").font(.title3) }
                        .buttonStyle(.plain).accessibilityLabel(t(.rename))
                }
                if !voice.tags.isEmpty { Text(voice.tags).font(.title3).foregroundStyle(.secondary) }
                Text("Qwen3-TTS · VoiceDesign").foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button(t(.exportSample)) { store.export(voice.sample, filename: voice.name) }
                Button(t(.restoreSample)) { draft = voice.transcript; previewClip = nil }
                Divider()
                Button(t(.removeFromLibrary), role: .destructive) { removing = true }
            } label: { Image(systemName: "ellipsis").frame(width: 23) }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel(t(.voiceOptions))
        }
    }

    private func generate() {
        let text = draft.trimmed
        submitting = true
        previewText = text
        previewClip = nil
        store.perform({ studio -> Result<Job, StudioError> in
            do { return .success(try studio.preview(voice.id, text: text)) }
            catch { return .failure(.describe(error)) }
        }) { result in
            submitting = false
            switch result {
            case .success(let job): previewId = job.id
            case .failure(let failure): store.problem = failure
            }
        }
    }
}
