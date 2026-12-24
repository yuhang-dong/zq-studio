import AVFoundation
import Foundation
import Testing
@testable import ZQCore

struct AudioEditingTests {
    @Test("400 毫秒标记不会读出，导出的单声道 WAV 在两段 100 毫秒录音之间正好有 9600 个静音采样点")
    func pauseWaveform() throws {
        let scene = try Scenario()
        let batch = AudioBatch(paths: scene.paths, job: UUID())
        try batch.begin()
        let first = try batch.record(tone())
        let second = try batch.record(tone(36))
        let output = try batch.assemble([(first, 400), (second, 0)])
        #expect(!FileManager.default.fileExists(atPath: scene.paths.file(output).path))
        try batch.publish()
        let file = try AVAudioFile(forReading: scene.paths.file(output))
        #expect(file.fileFormat.sampleRate == 24_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
        #expect(file.length == 14_400)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 14_400))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?.pointee)
        let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        #expect(samples[2400..<12000].allSatisfy { $0 == 0 })
        #expect(samples[..<2400].contains { abs($0) > 0.2 })
        #expect(samples[12000...].contains { abs($0) > 0.2 })
    }

    @Test("跨行文案保留句序和末尾停顿，重复停顿、超长停顿和特殊控制符都在提交前被拒绝")
    func markup() throws {
        let lines = try Script.parse("早上好，[pause=400]欢迎回来。\r\n\n第二句[pause=1000]")
        #expect(lines.map(\.text) == ["早上好，欢迎回来。", "第二句"])
        #expect(lines[0].parts == [Part("早上好，", pauseMs: 400), Part("欢迎回来。")])
        #expect(lines[1].markup == "第二句[pause=1000]")
        expectFailure("invalid_pause") { _ = try Script.parse("开始[pause=100][pause=200]结束") }
        expectFailure("invalid_pause") { _ = try Script.parse("结束[pause=5001]") }
        expectFailure("invalid_input") { _ = try Script.parse("结束<|im_end|>") }
    }

    @Test("无声、非有限值和过短输出不得成为可保存音色")
    func corruptOutput() throws {
        let scene = try Scenario()
        let batch = AudioBatch(paths: scene.paths, job: UUID())
        try batch.begin()
        var invalid = tone()
        invalid[100] = .nan
        expectFailure("invalid_audio") { _ = try batch.record(invalid) }
        expectFailure("invalid_audio") { _ = try batch.record([Float](repeating: 0, count: 2400)) }
        expectFailure("invalid_audio") { _ = try batch.record([0.25]) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: batch.directory.path).isEmpty)
    }

    @Test("只改停顿不加载模型、不改变分句录音，原版仍然可读")
    func respaceWithoutSpeech() async throws {
        let scene = try Scenario()
        let voice = try scene.sampleVoice()
        var review = Review(id: UUID(), script: try Script.parse("你好，[pause=400]朋友。\n欢迎回来。"),
                            voiceIds: [voice.id], selectedVoiceId: voice.id, language: .chinese)
        let first = AudioBatch(paths: scene.paths, job: UUID())
        try first.begin()
        let renderer = Renderer(model: .base, batch: first, load: { _ in
            TestEngine { request in
                #expect(!request.text.contains("[pause="))
                #expect(request.reference == scene.paths.file(voice.sample))
                #expect(request.transcript == voice.transcript)
                return tone()
            }
        }, progress: { _, _ in })
        let original = try await renderer.render(review, voice: voice, regenerate: nil, forceAll: false)
        try first.publish()
        review.takes.append(original)
        review.script[0].parts[0].pauseMs = 800
        #expect(review.stale)
        let second = AudioBatch(paths: scene.paths, job: UUID())
        try second.begin()
        let editor = Renderer(model: .base, batch: second, load: { _ in
            throw StudioError("unexpected_inference", "只改静音不应加载模型")
        }, progress: { _, _ in })
        let updated = try await editor.render(review, voice: voice, regenerate: nil, forceAll: false)
        try second.publish()
        #expect(updated.audio.frames - original.audio.frames == 9600)
        #expect(updated.readings[0].phrases == original.readings[0].phrases)
        #expect(updated.readings[1] == original.readings[1])
        #expect(try AVAudioFile(forReading: scene.paths.file(original.audio)).length == 16800)
        #expect(try AVAudioFile(forReading: scene.paths.file(updated.audio)).length == 26400)
    }
}
