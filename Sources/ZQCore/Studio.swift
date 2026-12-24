import Foundation
import CryptoKit

/// The GUI, headless MCP and worker use this same local service boundary.
/// Transactions make client writes atomic even if several agents run at once.
package final class Studio: Sendable {
    package let paths: StudioPaths
    package let files: ModelFiles
    let db: Database
    let launcher: WorkerLauncher

    package convenience init(paths: StudioPaths? = nil) throws {
        try self.init(paths: paths ?? StudioPaths(), launcher: WorkerLauncher())
    }
    init(paths: StudioPaths, launcher: WorkerLauncher) throws {
        self.paths = paths
        self.files = ModelFiles(paths: paths)
        db = try Database(paths: paths)
        self.launcher = launcher
        try recover()
    }

    package func modelList() -> [ModelInfo] { ModelID.allCases.map(files.info) }

    package func job(_ id: UUID) throws -> Job {
        try recover()
        return try db.read { try $0.get(Job.self, id) }
    }

    package func jobs(limit: Int = 20) throws -> [Job] {
        try recover()
        return try db.read { try $0.list(Job.self, limit: limit) }
    }

    package func activeJobs() throws -> [Job] {
        try recover()
        return try db.read { try $0.activeJobs() }
    }

    package func pendingJobs() throws -> [Job] {
        try recover()
        return try db.read { try $0.activeJobs() + $0.pausedJobs() }
    }

    package func revision() throws -> String? {
        try db.read { try $0.metadata("revision") }
    }

    func lockURL(_ id: UUID) -> URL { paths.locks.appending(path: id.uuidString) }

    /// A worker holds its lease for the entire job. A crash cannot leave an
    /// unkillable task, and we don't treat slow generation as a failure.
    func recover() throws {
        let active = try db.read { try $0.activeJobs() }
        for job in active {
            let elapsed = Date.now.timeIntervalSince(job.updated)
            if job.state == .queued && elapsed < 30 { continue }
            guard let lease = try Lease(lockURL(job.id)) else { continue }
            defer { withExtendedLifetime(lease) {} }
            try db.write { tx in
                var latest = try tx.get(Job.self, job.id)
                guard latest.state.active, latest.updated == job.updated else { return }
                switch latest.state {
                case .cancelling: latest.finish(.cancelled)
                case .pausing: latest.finish(.paused)
                default:
                    latest.finish(.failed, failure: .init("interrupted", StudioMessage(.workerDied), retryable: true,
                        suggestion: StudioMessage(.checkWorker)))
                }
                if latest.kind != .download {
                    try AudioBatch(paths: paths, job: latest.id).discard()
                }
                try finish(latest, in: tx)
            }
        }
    }

    func requireAvailable(_ reviewId: UUID, in tx: Transaction) throws {
        guard try !tx.activeJobs().contains(where: { $0.reviewId == reviewId }) else {
            throw StudioError("review_busy", StudioMessage(.renderBusy), retryable: true)
        }
    }

    func requireInstalled(_ id: ModelID) throws {
        guard files.isInstalled(id) else {
            throw StudioError("model_missing", StudioMessage(.missingModel, id.title), retryable: true,
                              suggestion: StudioMessage(.downloadFirst, id.rawValue))
        }
    }

    func baseModel(_ requested: ModelID?) throws -> ModelID {
        let id = requested ?? (files.isInstalled(.base) || !files.isInstalled(.light) ? .base : .light)
        guard id != .design else { throw StudioError("invalid_model", StudioMessage(.baseRequired)) }
        try requireInstalled(id)
        return id
    }

    func enqueue(_ token: String?, fingerprint: [String],
                 build: (Transaction, UUID) throws -> (Job, Request?)) throws -> Job {
        try recover()
        let key = try token?.checked(.requestID, limit: 120)
        let operation = try JSONEncoder().encode(fingerprint)
        let digest = SHA256.hash(data: operation).map { String(format: "%02x", $0) }.joined()
        let (job, launch) = try db.write { tx -> (Job, Bool) in
            if let key, let prior = try tx.previous(token: key, fingerprint: digest) { return (prior, false) }
            let id = UUID()
            let (job, request) = try build(tx, id)
            if let key { try tx.mark(token: key, fingerprint: digest, jobId: job.id) }
            if job.id == id {
                try tx.set(job)
                if let request { try tx.set(Work(id: id, instruction: request)) }
            }
            return (job, request != nil)
        }
        if launch { try dispatch(job.id) }
        return job
    }

    private func dispatch(_ id: UUID) throws {
        do { try launcher.launch(paths, id) }
        catch {
            let failure = StudioError("worker_missing", StudioMessage(.cannotStartWorker), retryable: true,
                                      suggestion: StudioMessage(.checkBundle))
            try fail(id, error: failure)
            throw failure
        }
    }

    func fail(_ id: UUID, error: StudioError) throws {
        try db.write { tx in
            var job = try tx.get(Job.self, id)
            guard job.state.active else { return }
            switch job.state {
            case .pausing: job.finish(.paused)
            case .cancelling: job.finish(.cancelled)
            default: job.finish(.failed, failure: error)
            }
            try finish(job, in: tx)
        }
    }

    private func finish(_ job: Job, in tx: Transaction) throws {
        var job = job
        if job.state == .cancelled && job.kind == .download {
            do { try files.discardPartial(job.model) }
            catch { job.finish(.failed, failure: .describe(error)) }
        }
        try tx.set(job)
        if job.state != .paused { try tx.delete(Work.self, job.id) }
    }

    package func install(_ id: ModelID, requestId: String? = nil) throws -> Job {
        try enqueue(requestId, fingerprint: ["download", id.rawValue]) { tx, key in
            if let running = try tx.activeJobs().first(where: { $0.model == id && $0.kind == .download }) {
                return (running, nil)
            }
            var job = Job(id: key, kind: .download, model: id, reviewId: nil)
            if files.isInstalled(id) {
                job.finish(.completed)
                return (job,nil)
            }
            if let prior = try tx.pausedDownload(id) {
                throw StudioError("download_paused", StudioMessage(.downloadPaused), retryable: true,
                                  suggestion: StudioMessage(.resumeJob, prior.id.uuidString))
            }
            return (job, .download)
        }
    }

    package func removeModel(_ id: ModelID) throws {
        try recover()
        try db.write { tx in
            guard try !tx.activeJobs().contains(where: { $0.model == id }) else {
                throw StudioError("model_busy", StudioMessage(.modelInUse), retryable: true)
            }
            if var paused = try tx.pausedDownload(id) {
                paused.finish(.cancelled)
                try tx.set(paused)
                try tx.delete(Work.self, paused.id)
            }
            try files.remove(id)
        }
    }

    package func control(_ id: UUID, _ action: JobControl) throws -> Job {
        try recover()
        let (job, resume) = try db.write { tx -> (Job, Bool) in
            var job = try tx.get(Job.self, id)
            let original = job.state
            switch (action, job.state) {
            case (.cancel, .paused), (.cancel, .queued):
                job.finish(.cancelled)
                try finish(job, in: tx)
                return (try tx.get(Job.self, id), false)
            case (.cancel, .running), (.cancel, .pausing):
                job.state = .cancelling; job.setDetail(StudioMessage(.canceling))
            case (.cancel, .cancelled), (.cancel, .cancelling):
                break
            case (.pause, _) where job.kind != .download:
                throw StudioError("invalid_action", StudioMessage(.cannotPause))
            case (.pause, .queued):
                job.finish(.paused)
            case (.pause, .running):
                job.state = .pausing; job.setDetail(StudioMessage(.pausing))
            case (.pause, .paused), (.pause, .pausing):
                break
            case (.resume, .paused):
                job.state = .queued; job.setDetail(StudioMessage(.resumePending))
            case (.resume, .queued), (.resume, .running):
                break
            default:
                throw StudioError("invalid_state", StudioMessage(.invalidState))
            }
            if job.state != original {
                job.updated = Date()
                try tx.set(job)
            }
            return (job, original == .paused && job.state == .queued)
        }
        if resume { try dispatch(job.id) }
        return job
    }
}

extension Transaction {
    func pausedDownload(_ id: ModelID) throws -> Job? {
        try pausedJobs().first { $0.model == id }
    }
}
