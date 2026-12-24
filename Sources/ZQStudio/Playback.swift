import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ZQCore

/// AVAudioPlayer is prepared off the main thread and transferred once. After
/// transfer it is only ever touched by Player on the main actor.
private final class PreparedAudio: @unchecked Sendable {
    let audio: AVAudioPlayer
    init(url: URL) throws {
        audio = try AVAudioPlayer(contentsOf: url)
        audio.enableRate = true
        guard audio.prepareToPlay() else {
            throw StudioError("output_device", StudioMessage(.audioDevice), retryable: true)
        }
    }
}

@MainActor @Observable
final class Player {
    var paths: StudioPaths?
    var onError: ((StudioError) -> Void)?
    var clip: Clip?
    var time = 0.0
    var playing = false
    var loading = false
    var rate: Float = 1 { didSet { audio?.rate = rate } }
    var muted = false { didSet { audio?.volume = muted ? 0 : 1 } }
    private var audio: AVAudioPlayer?
    private var timer: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private var pendingPlay = false

    func toggle(_ item: Clip) {
        if clip?.id != item.id {
            load(item, offset: 0, play: true)
        } else if loading {
            pendingPlay.toggle()
        } else if playing {
            audio?.pause()
            playing = false
            timer?.cancel()
        } else { play() }
    }

    func seek(_ fraction: Double, in item: Clip) {
        let offset = min(1, max(0, fraction)) * item.duration
        if clip?.id != item.id {
            load(item, offset: offset, play: false)
        } else {
            time = offset
            audio?.currentTime = offset
        }
    }

    func stop() {
        pending?.cancel()
        timer?.cancel()
        audio?.stop()
        audio = nil
        clip = nil
        time = 0
        playing = false
        loading = false
    }

    private func load(_ item: Clip, offset: Double, play: Bool) {
        guard let paths else { return }
        stop()
        time = offset
        clip = item
        loading = true
        pendingPlay = play
        pending = Task {
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try paths.requireComplete(item)
                    return try PreparedAudio(url: paths.file(item))
                }.value
                guard !Task.isCancelled else { return }
                audio = prepared.audio
                audio?.rate = rate
                audio?.volume = muted ? 0 : 1
                audio?.currentTime = time
                loading = false
                if pendingPlay { self.play() }
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                onError?((error as? StudioError) ?? StudioError("playback", StudioMessage(.openAudio)))
            }
        }
    }

    private func play() {
        guard let audio else { return }
        if time >= audio.duration - 0.01 { audio.currentTime = 0; time = 0 }
        guard audio.play() else {
            onError?(StudioError("output_device", StudioMessage(.playbackFailed), retryable: true))
            return
        }
        playing = true
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self, let current = self.audio else { return }
                if !current.isPlaying {
                    self.playing = false
                    self.time = current.duration
                    return
                }
                self.time = current.currentTime
            }
        }
    }
}

func clockText(_ seconds: Double) -> String {
    let time = max(0, Int(seconds))
    return String(format: "%02d:%02d", time / 60, time % 60)
}

struct PlayButton: View {
    @Environment(\.studioLanguage) private var t
    let player: Player
    let clip: Clip?
    var size: CGFloat = 28
    var prominent = false
    var name: String?

    var body: some View {
        let current = player.clip?.id == clip?.id && clip != nil
        let playing = current && player.playing
        Button {
            if let clip { player.toggle(clip) }
        } label: {
            ZStack {
                Circle().fill(prominent ? Color.brand : Color(nsColor: .controlBackgroundColor))
                Circle().strokeBorder(prominent ? .clear : Color.secondary.opacity(0.46), lineWidth: 0.85)
                if current && player.loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.39, weight: .medium))
                        .offset(x: playing ? 0 : size * 0.025)
                        .foregroundStyle(prominent ? Color.white : Color.primary)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .disabled(clip == nil)
        .buttonStyle(.plain)
        .opacity(clip == nil ? 0.42 : 1)
        .accessibilityLabel(t(playing ? .pauseClip : .playClip, name ?? t(.audio)))
        .help(t(playing ? .pauseClip : .playClip, name ?? t(.audio)))
    }
}

struct Waveform: View {
    @Environment(\.studioLanguage) private var t
    let player: Player
    var clip: Clip
    var tall = false
    var body: some View {
        let progress = player.clip?.id == clip.id ? player.time / clip.duration : 0.0
        GeometryReader { geometry in
            Canvas { context, size in
                let count = max(1, Int(size.width / (tall ? 3.2 : 3)))
                let center = size.height / 2
                let step = size.width / CGFloat(count)
                let start = progress * size.width
                guard !clip.peaks.isEmpty else { return }
                let scale = Double(max(1, clip.peaks.max() ?? 1))
                var before = Path(), after = Path()
                for i in 0..<count {
                    let x = (Double(i) + 0.5) * step
                    let lo = i * clip.peaks.count / count
                    let hi = max(lo + 1, (i + 1) * clip.peaks.count / count)
                    let height = max(0.9, sqrt(Double(clip.peaks[lo..<hi].max() ?? 0) / scale) * (center - 2))
                    let a = CGPoint(x: x, y: center - height)
                    let b = CGPoint(x: x, y: center + height)
                    if x < start { before.move(to: a); before.addLine(to: b) }
                    else { after.move(to: a); after.addLine(to: b) }
                }
                let style = StrokeStyle(lineWidth: tall ? 1.7 : 1.2, lineCap: .round)
                context.stroke(before, with: .color(.brand), style: style)
                context.stroke(after, with: .color(.secondary.opacity(tall ? 0.5 : 0.8)), style: style)
                if tall, progress > 0, progress < 1 {
                    context.fill(Path(CGRect(x: start, y: 1, width: 1.6, height: size.height - 1)), with: .color(.brand))
                    context.fill(Path(ellipseIn: CGRect(x: start - 3.2, y: 0, width: 8, height: 8)), with: .color(.brand))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                player.seek($0.location.x / max(1, geometry.size.width), in: clip)
            })
        }
        .frame(height: tall ? 40 : 25)
        .accessibilityElement()
        .accessibilityLabel(t(.position))
        .accessibilityValue(t(.timeOfTotal, clockText(progress * clip.duration), clockText(clip.duration)))
        .accessibilityAdjustableAction { direction in
            player.seek(progress + (direction == .increment ? 1 : -1) / clip.duration, in: clip)
        }
    }
}

struct SamplePlayer: View {
    let player: Player
    let clip: Clip
    let name: String
    var body: some View {
        HStack(spacing: 12) {
            PlayButton(player: player, clip: clip, name: name)
            Waveform(player: player, clip: clip)
            Text(clockText(clip.duration)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

extension StudioStore {
    func export(_ clip: Clip, filename: String) {
        guard let studio else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = filename.replacingOccurrences(of: "/", with: "-") + ".wav"
        panel.allowedContentTypes = [.wav]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.perform { _ in
                try studio.paths.requireComplete(clip)
                let source = studio.paths.file(clip)
                guard source.standardizedFileURL != url.standardizedFileURL else { return }
                let temporary = url.deletingLastPathComponent().appending(path: ".zq-\(UUID().uuidString).wav")
                let fm = FileManager.default
                try fm.copyItem(at: source, to: temporary)
                defer { try? fm.removeItem(at: temporary) }
                if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temporary) }
                else { try fm.moveItem(at: temporary, to: url) }
            }
        }
    }
}
