import Foundation
import Testing
@testable import ZQCore

struct LocalizationTests {
    @Test("A saved voice from an earlier build keeps its speech language when reopened")
    func legacyVoiceLanguage() throws {
        let scene = try Scenario()
        let voice = try scene.sampleVoice()
        let record = try JSONEncoder().encode(voice)
        var object = try #require(JSONSerialization.jsonObject(with: record) as? [String: Any])
        object["language"] = "japanese"
        let data = try JSONSerialization.data(withJSONObject: object)
        let restored = try JSONDecoder().decode(Voice.self, from: data)
        #expect(restored.id == voice.id)
        #expect(restored.language == .japanese)
        #expect(restored.sample == voice.sample)
    }

    @Test("An explicit interface choice overrides macOS, while System follows its supported languages in order")
    func languageSelection() {
        #expect(AppLanguage.resolve("ja", preferred: ["zh-Hans-CN"]) == .japanese)
        #expect(AppLanguage.resolve("system", preferred: ["fr-CA", "ru-RU", "en"]) == .russian)
        #expect(AppLanguage.resolve("system", preferred: ["zh-TW"]) == .traditional)
        #expect(AppLanguage.resolve("system", preferred: ["zh-HK"]) == .traditional)
        #expect(AppLanguage.resolve("system", preferred: ["zh-Hans-HK"]) == .simplified)
        #expect(AppLanguage.resolve("system", preferred: ["zh-CN"]) == .simplified)
        #expect(AppLanguage.resolve("unknown", preferred: ["de-DE"]) == .english)
    }

    @Test("Every shipping language translates every key and preserves all interpolation arguments",
          arguments: AppLanguage.allCases)
    func resources(language: AppLanguage) throws {
        let english = try #require(AppLanguage.tables[.english])
        let table = try #require(AppLanguage.tables[language])
        #expect(Set(table.keys) == Set(TextKey.allCases.map(\.rawValue)))
        for (key, value) in table {
            let reference = try #require(english[key])
            #expect(!value.trimmed.isEmpty, "\(language) / \(key)")
            let markers: (String) -> [String] = { text in
                text.matches(of: /\{[0-9]+\}/).map { String($0.0) }.sorted()
            }
            #expect(markers(value) == markers(reference), "\(language) / \(key)")
        }
    }

    @Test("Reordered times and literal voice names containing braces or percent signs survive substitution")
    func interpolation() {
        #expect(AppLanguage.japanese(.timeOfTotal, "00:01", "01:20") == "01:20のうち00:01")
        #expect(AppLanguage.russian(.playClip, "R&B {0} 100%") == "Воспроизвести «R&B {0} 100%»")
        #expect(AppLanguage.russian.seconds(450) == "0,45 с")
    }

    @Test("A worker error survives persistence, translates its field and stays machine-readable on MCP")
    func workerFailure() throws {
        let idea = VoiceIdea(name: "", description: "A clear, natural voice")
        let error = try #require(throws: StudioError.self) { try idea.validated() }
        var job = Job(id: UUID(), kind: .design, model: .design, reviewId: nil)
        job.finish(.failed, failure: error)
        let data = try JSONEncoder().encode(job)
        let restored = try JSONDecoder().decode(Job.self, from: data)
        #expect(restored.detail(in: .simplified).contains("音色名称应为 1–28"))
        #expect(restored.detail(in: .english).contains("Voice name must contain 1–28"))
        let wire = try JSONEncoder().encode(restored.failure?.wire)
        let payload = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        #expect(Set(payload.keys) == ["code", "message", "retryable"])
        #expect(payload["code"] as? String == "invalid_input")
    }

    @Test("A pre-localization failure retains its original explanation and recovery suggestion")
    func legacyFailure() throws {
        let record = #"{"code":"disk_full","message":"本机磁盘空间不足。","retryable":true,"suggestion":"请释放空间后重试。"}"#
        let failure = try JSONDecoder().decode(StudioError.self, from: Data(record.utf8))
        #expect(failure.message(in: .english) == "本机磁盘空间不足。")
        #expect(failure.suggestion(in: .japanese) == "请释放空间后重试。")
        #expect(failure.retryable)
    }
}
