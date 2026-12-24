import Foundation
import Testing
@testable import ZQCore

struct RuntimeTests {
    @Test("模型目录有用户文案时拒绝整目录删除，所有原文件均保留")
    func protectUnmanagedFiles() throws {
        let scene = try Scenario()
        let folder = scene.paths.installed(.base)
        try folder.requirePrivateDirectory()
        let draft = folder.appending(path: "user-narration.txt")
        let knownAsset = folder.appending(path: "merges.txt")
        try Data("旁白文案".utf8).write(to: draft)
        try Data("vocabulary".utf8).write(to: knownAsset)
        expectFailure("model_directory_changed") { try scene.studio.removeModel(.base) }
        #expect(try String(contentsOf: draft, encoding: .utf8) == "旁白文案")
        #expect(try String(contentsOf: knownAsset, encoding: .utf8) == "vocabulary")
    }

    @Test("两个客户端争用同一下载只产生一个任务，幂等键不能被其他模型冒用")
    func concurrentDownloads() async throws {
        let scene = try Scenario()
        let second = try Studio(paths: scene.paths, launcher: .init(launch: { _,_ in }))
        async let a = Task.detached { try scene.studio.install(.base, requestId: "setup-voice") }.value
        async let b = Task.detached { try second.install(.base) }.value
        let (left, right) = try await (a, b)
        #expect(left.id == right.id)
        #expect(try scene.studio.activeJobs().count == 1)
        expectFailure("request_conflict") { _ = try second.install(.light, requestId: "setup-voice") }
        expectFailure("model_busy") { try second.removeModel(.base) }
        _ = try second.control(right.id, .cancel)
        let retry = try scene.studio.install(.base, requestId: "setup-voice")
        #expect(retry.state == .cancelled)
        #expect(try second.activeJobs().isEmpty)
    }

    @Test("已暂停下载跨进程保留文件，恢复时使用相同任务，取消时只清理该模型")
    func pausedTransfer() throws {
        let scene = try Scenario()
        let job = try scene.studio.install(.design)
        let first = scene.paths.partial(.design)
        let other = scene.paths.partial(.base)
        for dir in [first, other] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([1, 2]).write(to: dir.appending(path: "model.safetensors"))
        }
        _ = try scene.studio.control(job.id, .pause)
        let second = try Studio(paths: scene.paths, launcher: .init(launch: { _, _ in }))
        #expect(try second.job(job.id).state == .paused)
        #expect(try Data(contentsOf: first.appending(path: "model.safetensors")) == Data([1, 2]))
        expectFailure("download_paused") { _ = try second.install(.design) }
        let resumed = try second.control(job.id, .resume)
        #expect(resumed.id == job.id)
        #expect(resumed.state == .queued)
        _ = try second.control(job.id, .cancel)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try Data(contentsOf: other.appending(path: "model.safetensors")) == Data([1, 2]))
    }

    @Test("推理开始后另一客户端取消，即使设备随后返回样本也不得发布成功结果")
    func cancelWhileGenerating() async throws {
        let scene = try Scenario()
        let second = try Studio(paths: scene.paths)
        let job = try scene.designJob()
        let review = try #require(job.reviewId)
        let started = AsyncStream<Void>.makeStream()
        let task = Task {
            defer { started.continuation.finish() }
            try await scene.studio.runJob(job.id) { _ in
                TestEngine { _ in
                    started.continuation.yield()
                    // Model a native operation that returns frames even after cancellation.
                    try? await Task.sleep(for: .seconds(3))
                    return tone()
                }
            }
        }
        for await _ in started.stream { break }
        #expect(try second.job(job.id).state == .running)
        _ = try second.control(job.id, .cancel)
        try await task.value
        let result = try second.job(job.id)
        #expect(result.state == .cancelled)
        #expect(result.output == nil)
        #expect(try second.reviewVoices(review).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: scene.paths.audio.appending(path: job.id.uuidString).path))
        #expect(!FileManager.default.fileExists(atPath: scene.paths.staging.appending(path: job.id.uuidString).path))
    }

    @Test("后台异常退出后再次启动会标记中断并清除临时录音，不能伪报完成或永久锁住任务")
    func crashedWorker() throws {
        let scene = try Scenario()
        var job = try scene.designJob()
        job.state = .running
        try scene.studio.db.write { try $0.set(job) }
        let batch = AudioBatch(paths: scene.paths, job: job.id)
        try batch.begin()
        _ = try batch.record(tone())
        let reopened = try Studio(paths: scene.paths)
        let result = try reopened.job(job.id)
        #expect(result.state == .failed)
        #expect(result.failure?.code == "interrupted")
        #expect(result.failure?.retryable == true)
        #expect(!FileManager.default.fileExists(atPath: batch.directory.path))
        #expect(try reopened.db.read { try $0.find(Work.self, job.id) } == nil)
    }

    @Test("模型加载报错时任务带可操作的原因，候选音色不会进入审听和音色库")
    func modelLoadFailure() async throws {
        let scene = try Scenario()
        let job = try scene.designJob()
        try await scene.studio.runJob(job.id) { _ in
            throw StudioError("metal_unavailable", "Metal 不可用", suggestion: "检查设备。")
        }
        let result = try scene.studio.job(job.id)
        #expect(result.state == .failed)
        #expect(result.failure?.code == "metal_unavailable")
        #expect(result.failure?.suggestion == "检查设备。")
        #expect(try scene.studio.voices().isEmpty)
        let reviewId = try #require(job.reviewId)
        #expect(try scene.studio.reviewVoices(reviewId).isEmpty)
    }

    @Test("移除模型只解除自己的硬链接，保留其他模型、音色和参考录音")
    func sharedAssets() throws {
        let scene = try Scenario()
        let voice = try scene.sampleVoice()
        let a = scene.paths.installed(.base)
        let b = scene.paths.installed(.light)
        try a.requirePrivateDirectory()
        try b.requirePrivateDirectory()
        let bytes = Data([1,2,3,4])
        try bytes.write(to: a.appending(path: "merges.txt"))
        try FileManager.default.linkItem(at: a.appending(path: "merges.txt"), to: b.appending(path: "merges.txt"))
        #expect(scene.studio.files.info(.base).reclaimableBytes == 0)
        try scene.studio.removeModel(.base)
        #expect(scene.studio.files.info(.light).reclaimableBytes == 4)
        #expect(try Data(contentsOf: b.appending(path: "merges.txt")) == bytes)
        #expect(try scene.studio.voice(voice.id) == voice)
        #expect(FileManager.default.fileExists(atPath: scene.paths.file(voice.sample).path))
    }
}
