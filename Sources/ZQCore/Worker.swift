import Foundation

extension Studio {
    /// Called by the bundled worker process. Never hold SQLite across a kernel
    /// launch, network request, model validation or queue wait.
    package func runJob(_ id: UUID, load: @escaping EngineFactory) async throws {
        let lease = try await acquire(id.uuidString)
        defer { withExtendedLifetime(lease) {} }
        guard let (job, request) = try claim(id) else { return }
        let batch = AudioBatch(paths: paths, job: id)
        let task = Task {
            try await execute(job, request: request, batch: batch, load: load)
        }
        let monitor = Task {
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(180))
                    guard try db.read({ try $0.get(Job.self, id).state }) == .running else {
                        task.cancel()
                        return
                    }
                }
            } catch {
                if !Task.isCancelled { task.cancel() }
            }
        }
        defer { monitor.cancel() }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            let failure = StudioError.describe(error)
            if job.kind != .download { try? batch.discard() }
            try fail(id, error: failure)
        }
    }

    private func acquire(_ name: String) async throws -> Lease {
        let url = paths.locks.appending(path: name)
        while true {
            try Task.checkCancellation()
            if let lock = try Lease(url) { return lock }
            try await Task.sleep(for: .milliseconds(120))
        }
    }

    private func claim(_ id: UUID) throws -> (Job, Request)? {
        try db.write { tx in
            var job = try tx.get(Job.self, id)
            guard job.state == .queued else { return nil }
            let request = try tx.get(Work.self, id).instruction
            job.state = .running
            job.setDetail(StudioMessage(job.kind == .download ? .awaitDownload : .awaitGPU))
            job.updated = Date()
            try tx.set(job)
            return (job, request)
        }
    }

    private func update(_ id: UUID, fraction: Double, detail: StudioMessage) throws {
        try Task.checkCancellation()
        try db.write { tx in
            var job = try tx.get(Job.self, id)
            guard job.state == .running else { throw CancellationError() }
            job.progress = min(0.99, max(0, fraction))
            job.setDetail(detail)
            job.updated = Date()
            try tx.set(job)
        }
    }

    private func complete(_ id: UUID, publish: (Transaction, inout Job) throws -> Void) throws {
        try Task.checkCancellation()
        try db.write { tx in
            var job = try tx.get(Job.self, id)
            guard job.state == .running else { throw CancellationError() }
            try publish(tx, &job)
            job.finish(.completed)
            try tx.set(job)
            try tx.delete(Work.self, job.id)
        }
    }

    private func execute(_ job: Job, request: Request, batch: AudioBatch,
                         load: @escaping EngineFactory) async throws {
        let progress: JobProgress = { [self] fraction, detail in
            try update(job.id, fraction: fraction, detail: detail)
        }
        if case .download = request {
            let transfer = try await acquire("transfer")
            defer { withExtendedLifetime(transfer) {} }
            let dir = try await files.prepare(job.model) { done, total in
                try progress(Double(done) / Double(total) * 0.98, StudioMessage(.downloading))
            }
            try progress(0.98, StudioMessage(.awaitValidation))
            let metal = try await acquire("metal")
            defer { withExtendedLifetime(metal) {} }
            try progress(0.99, StudioMessage(.validating))
            _ = try await load(dir)
            try complete(job.id) { _, _ in try files.publish(job.model) }
            return
        }

        let metal = try await acquire("metal")
        defer { withExtendedLifetime(metal) {} }
        try batch.begin()
        let renderer = Renderer(model: job.model, batch: batch, load: load, progress: progress)
        switch (request, job.reviewId, job.voiceId) {
        case let (.design(ideas, text, language), reviewId?, _):
            let candidates = try await renderer.design(ideas, sample: text, language: language)
            try complete(job.id) { tx, _ in
                var review = try tx.get(Review.self, reviewId)
                for voice in candidates { try tx.set(voice) }
                review.voiceIds = candidates.map(\.id)
                review.touch()
                try tx.set(review)
                try batch.publish()
            }
        case let (.render(regenerate, forceAll), reviewId?, voiceId?):
            let source = try review(reviewId)
            let take = try await renderer.render(source, voice: voice(voiceId),
                                                 regenerate: regenerate, forceAll: forceAll)
            try complete(job.id) { tx, state in
                var current = try tx.get(Review.self, reviewId)
                guard current.version == source.version, current.script == source.script,
                      current.selectedVoiceId == voiceId else {
                    throw StudioError("stale_review", StudioMessage(.renderChanged), retryable: true)
                }
                // Preserve feedback written while the render was running.
                current.takes.append(take)
                current.touch()
                state.output = take.audio
                state.resultVersion = take.number
                try tx.set(current)
                try batch.publish()
            }
        case let (.preview(text, language), _, voiceId?):
            let output = try await renderer.preview(voice(voiceId), text: text, language: language)
            try complete(job.id) { _, state in
                state.output = output
                try batch.publish()
            }
        default:
            throw StudioError("job_corrupt", StudioMessage(.missingWork))
        }
    }
}
