import Foundation
import Testing
@testable import ZQCore

struct ReviewTests {
    @Test("成品 WAV 被截断时，即使文件还在也不能确认配音")
    func truncatedRecording() throws {
        let scene = try Scenario()
        let voice = try scene.sampleVoice()
        let script = try Script.parse("一条已完成的旁白。")
        let reading = Reading(line: script[0], phrases: [voice.sample], audio: voice.sample)
        var review = Review(id: UUID(), script: script, voiceIds: [voice.id],
                            selectedVoiceId: voice.id, language: .chinese)
        review.takes.append(Take(id: UUID(), number: 1, voiceId: voice.id, model: .base,
                                 readings: [reading], audio: voice.sample, created: .now))
        try scene.studio.db.write { try $0.set(review) }
        let file = try FileHandle(forWritingTo: scene.paths.file(voice.sample))
        try file.truncate(atOffset: 44)
        try file.close()
        expectFailure("audio_corrupt") { try scene.studio.confirm(review.id, expected: review.change) }
        #expect(try !scene.studio.review(review.id).confirmed)
    }

    @Test("同一段文字出现两次时，以字符位置定位选区，改稿和重开数据库不改变原批注")
    func repeatedQuote() throws {
        let scene = try Scenario()
        let script = try Script.parse("请听，[pause=300]请听，慢一些。")
        let voice = try scene.sampleVoice()
        let review = Review(id: UUID(), script: script, voiceIds: [voice.id], selectedVoiceId: voice.id, language: .chinese)
        try scene.studio.db.write { try $0.set(review) }
        let line = script[0]
        expectFailure("quote_mismatch") {
            try scene.studio.annotate(review.id, lineId: line.id, quote: "请听", offset: 2,
                                      body: "后一个词放轻。", expected: review.change)
        }
        let annotated = try scene.studio.annotate(review.id, lineId: line.id, quote: "请听", offset: 3,
                                                  body: "后一个词放轻。", expected: review.change)
        let other = try Studio(paths: scene.paths)
        expectFailure("stale_review") {
            try other.editScript(review.id, lines: Script.parse("过期改稿。"), expected: review.change)
        }
        _ = try other.editScript(review.id, lines: Script.parse("新的第一句话。"), expected: annotated.change)
        let saved = try #require(scene.studio.review(review.id).comments.first)
        #expect(saved.lineId == line.id)
        #expect(saved.source?.markup == "请听，[pause=300]请听，慢一些。")
        #expect(saved.quote == "请听")
        #expect(saved.offset == 3)
        #expect(saved.onDraft == true)
        #expect(saved.sourceChange == review.change)
        #expect(saved.body == "后一个词放轻。")
    }

    @Test("重录时写入的反馈保留在原版本，改稿与切换音色均阻止确认旧录音")
    func feedbackDuringRender() async throws {
        let scene = try Scenario()
        let studio = scene.studio
        let voice = try scene.sampleVoice()
        let otherVoice = try scene.sampleVoice()
        let lines = try Script.parse("只保留这一句。")
        let reading = Reading(line: lines[0], phrases: [voice.sample], audio: voice.sample)
        let original = Take(id: UUID(), number: 1, voiceId: voice.id, model: .base,
                            readings: [reading], audio: voice.sample, created: Date())
        var initial = Review(id: UUID(), script: lines, voiceIds: [voice.id], selectedVoiceId: voice.id, language: .chinese)
        initial.takes = [original]
        let review = initial
        let job = Job(id: UUID(), kind: .render, model: .base, reviewId: review.id, voiceId: voice.id)
        try studio.db.write { tx in
            try tx.set(review)
            try tx.set(job)
            try tx.set(Work(id: job.id, instruction: .render(regenerate: lines.first?.id, forceAll: false)))
        }
        let second = try Studio(paths: scene.paths)
        try await studio.runJob(job.id) { _ in
            TestEngine { _ in
                try second.annotate(review.id, lineId: lines[0].id, body: "前一版的开头放松一些。", expected: review.change)
                return tone(50)
            }
        }
        let latest = try second.review(review.id)
        #expect(latest.version == 2)
        #expect(latest.takes.first == original)
        #expect(latest.comments.first?.version == 1)
        #expect(latest.comments.first?.onDraft == false)
        let approved = try studio.confirm(review.id, expected: latest.change)
        #expect(approved.confirmed)
        let changed = try studio.select(otherVoice.id, reviewId: review.id, expected: approved.change)
        #expect(changed.stale && !changed.confirmed)
        expectFailure("not_rendered") { try studio.confirm(review.id, expected: changed.change) }
        let restored = try studio.select(voice.id, reviewId: review.id, expected: changed.change)
        let dirty = try studio.editScript(review.id, lines: Script.parse("请改为另一句。"), expected: restored.change)
        #expect(!dirty.confirmed && dirty.stale)
        expectFailure("not_rendered") { try studio.confirm(review.id, expected: dirty.change) }
        #expect(try studio.review(review.id).latest?.confirmedAt != nil)
    }

    @Test("取消收藏和移出音色库不会让使用该音色的旧配音失去参考录音")
    func unsaveVoice() throws {
        let scene = try Scenario()
        let voice = try scene.sampleVoice()
        let review = Review(id: UUID(), script: try Script.parse("第一行。"), voiceIds: [voice.id],
                            selectedVoiceId: voice.id, language: .chinese)
        try scene.studio.db.write { try $0.set(review) }
        try scene.studio.editVoice(voice.id, favorite: true)
        #expect(try scene.studio.voices().first?.favorite == true)
        try scene.studio.editVoice(voice.id, saved: false)
        #expect(try scene.studio.voices().isEmpty)
        let retained = try #require(scene.studio.reviewVoices(review.id).first)
        #expect(!retained.favorite && !retained.saved)
        #expect(retained.sample == voice.sample)
        #expect(FileManager.default.fileExists(atPath: scene.paths.file(voice.sample).path))
    }
}
