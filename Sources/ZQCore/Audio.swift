import Foundation

/// Each job publishes a directory in one rename. Immutable phrases can be
/// referenced by later versions, including after the original model is removed.
struct AudioBatch: Sendable {
    let paths: StudioPaths
    let job: UUID
    var directory: URL { paths.staging.appending(path: job.uuidString) }
    var published: URL { paths.audio.appending(path: job.uuidString) }

    func begin() throws { try directory.requirePrivateDirectory() }

    func publish() throws {
        try FileManager.default.moveItem(at: directory, to: published)
    }

    func discard() throws {
        for url in [directory, published] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    func url(_ clip: Clip) -> URL {
        clip.group == job ? directory.appending(path: clip.id.uuidString + ".wav") : paths.file(clip)
    }

    func record(_ samples: [Float]) throws -> Clip {
        guard samples.count >= Clip.sampleRate / 12, samples.allSatisfy(\.isFinite),
              let peak = samples.lazy.map({ abs($0) }).max(), peak > 0.001 else {
            throw StudioError("invalid_audio", StudioMessage(.noSpeech), retryable: true,
                              suggestion: StudioMessage(.tryVoice))
        }
        // Keep the native dynamics. A short fade prevents seam clicks. Trim
        // only long model padding; explicit pauses are appended separately.
        let threshold = min(0.002, 0.01 * peak)
        let margin = Clip.sampleRate / 25
        let start = max(0, (samples.firstIndex { abs($0) > threshold } ?? 0) - margin)
        let end = min(samples.count, (samples.lastIndex { abs($0) > threshold } ?? samples.count - 1) + 1 + margin)
        let gain = min(1, 0.98 / peak)
        var pcm = [Int16]()
        pcm.reserveCapacity(end - start)
        for i in start..<end {
            let fade = min(1, Float(min(i - start, end - i - 1)) / 120)
            pcm.append(Int16(clamping: Int((samples[i] * gain * fade * 32767).rounded())).littleEndian)
        }
        return try write(frames: pcm.count) { writer in
            try pcm.withUnsafeBytes { try writer.append(Data($0)) }
        }
    }

    /// Stream 16-bit mono PCM. Even long scripts never accumulate all decoded
    /// samples in memory. If no silence is needed, reuse a single input file.
    func assemble(_ pieces: [(clip: Clip, pauseMs: Int)]) throws -> Clip {
        guard !pieces.isEmpty else { throw StudioError("empty_audio", StudioMessage(.noClips)) }
        if pieces.count == 1, let only = pieces.first, only.pauseMs == 0 { return only.clip }
        let frames = pieces.reduce(0) { $0 + $1.clip.frames + $1.pauseMs * (Clip.sampleRate / 1000) }
        return try write(frames: frames) { writer in
            for piece in pieces {
                try Task.checkCancellation()
                let input = try FileHandle(forReadingFrom: url(piece.clip))
                defer { try? input.close() }
                guard try input.read(upToCount: 44) == Self.header(piece.clip.frames) else {
                    throw StudioError("audio_corrupt", StudioMessage(.corruptClip), suggestion: StudioMessage(.regenerateAll))
                }
                var left = piece.clip.frames * 2
                while left > 0 {
                    try Task.checkCancellation()
                    guard let bytes = try input.read(upToCount: min(left, 131_072)),
                          !bytes.isEmpty, bytes.count.isMultiple(of: 2) else {
                        throw StudioError("audio_corrupt", StudioMessage(.partialClip), suggestion: StudioMessage(.regenerateAll))
                    }
                    try writer.append(bytes)
                    left -= bytes.count
                }
                if piece.pauseMs != 0 {
                    try writer.append(Data(count: piece.pauseMs * (Clip.sampleRate / 1000) * 2))
                }
            }
        }
    }

    private func write(frames: Int, body: (inout PCMWriter) throws -> Void) throws -> Clip {
        guard frames > 0, frames <= (Int(UInt32.max) - 36) / 2 else {
            throw StudioError("audio_too_long", StudioMessage(.wavLimit))
        }
        let id = UUID()
        let url = directory.appending(path: id.uuidString + ".wav")
        try Self.header(frames).write(to: url, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        var writer = PCMWriter(handle: file, frames: frames)
        try body(&writer)
        guard writer.position == frames else {
            throw StudioError("audio_corrupt", StudioMessage(.lengthMismatch))
        }
        try file.close()
        return Clip(id: id, group: job, frames: frames, peaks: writer.peaks)
    }

    fileprivate static func header(_ frames: Int) -> Data {
        var bytes = Data()
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        bytes.append(contentsOf: "RIFF".utf8)
        number(UInt32(36 + frames * 2))
        bytes.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(1))
        number(UInt32(Clip.sampleRate))
        number(UInt32(Clip.sampleRate * 2))
        number(UInt16(2))
        number(UInt16(16))
        bytes.append(contentsOf: "data".utf8)
        number(UInt32(frames * 2))
        return bytes
    }
}

extension StudioPaths {
    /// Check the complete container layout written by AudioBatch. A leftover
    /// header or zero-length file is not an available recording.
    package func isComplete(_ clip: Clip) -> Bool {
        let url = file(clip)
        guard (1...((Int(UInt32.max) - 36) / 2)).contains(clip.frames),
              url.regularFileSize == 44 + Int64(clip.frames) * 2,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 44)) == AudioBatch.header(clip.frames)
    }

    package func requireComplete(_ clip: Clip) throws {
        guard isComplete(clip) else {
            throw StudioError("audio_corrupt", StudioMessage(.missingRecording), retryable: true,
                              suggestion: StudioMessage(.regenerateMissing))
        }
    }
}

private struct PCMWriter {
    let handle: FileHandle
    let frames: Int
    var position = 0
    var peaks = [UInt8](repeating: 0, count: 180)

    mutating func append(_ data: Data) throws {
        guard data.count.isMultiple(of: 2), position + data.count / 2 <= frames else {
            throw StudioError("audio_corrupt", StudioMessage(.sampleSize))
        }
        try handle.write(contentsOf: data)
        data.withUnsafeBytes { buffer in
            for sample in buffer.bindMemory(to: Int16.self) {
                let slot = position * peaks.count / frames
                peaks[slot] = max(peaks[slot], UInt8(clamping: Int(sample.magnitude) >> 7))
                position += 1
            }
        }
    }
}
