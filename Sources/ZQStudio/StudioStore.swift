import AppKit
import Observation
import ZQCore
import ZQSetup

enum Page: Hashable { case review, library }
enum SettingsPage: Hashable { case agents, models }

struct RecentNarration: Identifiable {
    var id: UUID
    var title: String
}

/// The revision is read before the data so changes during a refresh always
/// schedule a further refresh. No audio, model or SQLite I/O on the UI thread.
struct DesktopSnapshot: Sendable {
    var revision: String?
    var review: Review?
    var candidates: [Voice] = []
    var voices: [Voice] = []
    var jobs: [Job] = []
    var models: [ModelInfo] = []
    var recent: [RecentNarration] = []
    var recommendedBytes: Int64 = 0
    var availableBytes: Int64?

    static func read(_ studio: Studio, selected: UUID?, prior: String?, force: Bool) throws -> Self? {
        let revision = try studio.revision()
        if !force, revision == prior { return nil }
        let pending = try studio.pendingJobs()
        let recent = try studio.recentReviews(limit: 18).filter { item in
            !item.voiceIds.isEmpty || pending.contains { $0.reviewId == item.id }
        }
        let current = try selected.map(studio.review) ?? recent.first
        let latest = try studio.jobs(limit: 30)
        let jobs = pending + latest.filter { job in !pending.contains { $0.id == job.id } }
        let space = try? studio.paths.models.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        return try Self(
            revision: revision, review: current,
            candidates: current.map { try studio.reviewVoices($0.id) } ?? [], voices: studio.voices(),
            jobs: jobs, models: studio.modelList(),
            recent: recent.map { RecentNarration(id: $0.id, title: $0.script.first?.text ?? "") },
            recommendedBytes: studio.files.estimate([.design, .base]), availableBytes: space)
    }
}

@Observable @MainActor
final class StudioStore {
    var languagePreference = UserDefaults.standard.string(forKey: "interfaceLanguage") ?? AppLanguage.system {
        didSet { UserDefaults.standard.set(languagePreference, forKey: "interfaceLanguage") }
    }
    var language: AppLanguage { AppLanguage.resolve(languagePreference) }

    var state = DesktopSnapshot()
    var page: Page = .review
    var comparison: Int?
    var settingsPage: SettingsPage = .agents
    var libraryID: UUID?
    var query = ""
    var loading = true
    var onboarding = false
    var problem: StudioError?
    var startupFailure: StudioError?
    var agentStatus = [Agent: AgentStatus]()
    var agentErrors = [Agent: StudioError]()
    var busyAgents = Set<Agent>()
    var configuring = false
    var server: URL?
    private(set) var studio: Studio?
    private var agents: AgentSetup?
    private var selected: UUID?
    private var generation: UInt64 = 0
    private var starting = false
    private var poller: Task<Void, Never>?
    let player = Player()

    var currentJob: Job? {
        guard let review = state.review else { return nil }
        return state.jobs.first { $0.reviewId == review.id }
    }

    func start() async {
        guard studio == nil, !starting else { return }
        starting = true
        loading = true
        startupFailure = nil
        defer { starting = false; loading = false }
        do {
            let (studio, server, welcome) = try await Task.detached(priority: .userInitiated) {
                let studio = try Studio()
                let welcome = !FileManager.default.fileExists(atPath: studio.paths.root.appending(path: ".setup-complete").path)
                return (studio, try StudioPaths.sibling("zqstudio-mcp"), welcome)
            }.value
            self.studio = studio
            self.server = server
            self.player.paths = studio.paths
            self.player.onError = { [weak self] error in self?.problem = error }
            self.agents = AgentSetup(paths: studio.paths, server: server)
            onboarding = welcome && selected == nil
            await refresh(force: true)
            if onboarding { checkAgents() }
            poller = Task { [weak self] in
                var interval = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self else { return }
                    interval += 1
                    let hasWork = state.jobs.contains { $0.state.active }
                    await refresh(force: hasWork && interval.isMultiple(of: 6))
                }
            }
        } catch { startupFailure = StudioError.describe(error) }
    }

    func refresh(force: Bool = true) async {
        guard let studio else { return }
        generation &+= 1
        let request = generation
        let id = selected, revision = state.revision
        do {
            let updated = try await Task.detached(priority: .utility) {
                try DesktopSnapshot.read(studio, selected: id, prior: revision, force: force)
            }.value
            if let updated, generation == request {
                state = updated
                selected = updated.review?.id
            }
        } catch {
            guard generation == request else { return }
            let failure = StudioError.describe(error)
            if failure.code == "not_found" { selected = state.review?.id }
            problem = failure
        }
    }

    func open(_ reviewId: UUID) {
        player.stop()
        comparison = nil
        selected = reviewId
        page = .review
        onboarding = false
        Task { await refresh() }
    }

    func finishSetup() {
        guard let studio else { return }
        onboarding = false
        Task {
            do {
                try await Task.detached {
                    try Data().write(to: studio.paths.root.appending(path: ".setup-complete"), options: .atomic)
                }.value
            } catch { problem = .describe(error) }
        }
    }

    func perform<T: Sendable>(_ operation: @escaping @Sendable (Studio) throws -> T,
                              after: @escaping (T) -> Void = { _ in }) {
        guard let studio else { return }
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try operation(studio) }.value
                await refresh()
                after(result)
            } catch {
                await refresh()
                problem = .describe(error)
            }
        }
    }

    func choose(_ voice: Voice, in review: Review) {
        perform({ try $0.select(voice.id, reviewId: review.id, expected: review.change) }) { _ in
            self.player.stop()
            self.comparison = nil
            self.page = .review
        }
    }

    func render(_ review: Review, line: UUID? = nil) {
        perform { try $0.render(review.id, expected: review.change, regenerate: line) }
    }
    func control(_ job: Job, _ action: JobControl) {
        perform { try $0.control(job.id, action) }
    }
    func download(_ model: ModelID) {
        if let job = transfer(model), job.state == .paused { control(job, .resume) }
        else { perform { try $0.install(model) } }
    }
    func transfer(_ model: ModelID) -> Job? {
        state.jobs.first { $0.kind == .download && $0.model == model }
    }

    func checkAgents() {
        Task {
            for agent in Agent.allCases { await agentAction(.inspect, for: agent) }
        }
    }

    func agentAction(_ action: AgentAction, for agent: Agent, custom: URL? = nil) async {
        guard let agents, !busyAgents.contains(agent) else { return }
        let key = "Executable." + agent.id
        let location = custom ?? UserDefaults.standard.url(forKey: key)
        busyAgents.insert(agent)
        agentErrors[agent] = nil
        defer { busyAgents.remove(agent) }
        do {
            let status = try await agents.perform(action, for: agent, custom: location)
            agentStatus[agent] = status
            if let custom, status != .unavailable { UserDefaults.standard.set(custom, forKey: key) }
        } catch {
            agentErrors[agent] = StudioError.describe(error)
            agentStatus[agent] = (try? await agents.perform(.inspect, for: agent, custom: location)) ?? .unreadable
        }
    }

    func setup(clients: Set<Agent>, models: Bool) async {
        guard let studio, !configuring else { return }
        configuring = true
        defer { configuring = false }
        for agent in clients where agentStatus[agent] == .available {
            await agentAction(.install, for: agent)
        }
        if models {
            for model in [ModelID.design, .base] where !state.models.contains(where: { $0.id == model && $0.installed }) {
                let paused = transfer(model).flatMap { $0.state == .paused ? $0.id : nil }
                do {
                    _ = try await Task.detached {
                        if let paused { return try studio.control(paused, .resume) }
                        return try studio.install(model)
                    }.value
                } catch { problem = .describe(error) }
            }
        }
        await refresh()
    }
}
