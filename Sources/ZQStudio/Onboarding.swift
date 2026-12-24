import SwiftUI
import ZQCore
import ZQSetup

struct Onboarding: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    @State private var selected = Set<Agent>()
    @State private var models = true
    @State private var initialized = false
    @State private var submitted = false

    private var clients: Set<Agent> { selected.filter { store.agentStatus[$0] == .available } }
    private var recommended: [ModelInfo] { store.state.models.filter { $0.id != .light } }
    private var needed: Bool { recommended.contains { !$0.installed } }
    private var download: Bool {
        models && recommended.contains { item in
            !item.installed && store.transfer(item.id)?.state.active != true
        }
    }
    private var title: String {
        if store.configuring { return t(.configuring) }
        if submitted { return clients.isEmpty && !download ? t(.enterStudio) : t(.retryItems) }
        if !clients.isEmpty { return download ? t(.installDownload) : t(.installMCP) }
        return download ? t(.downloadModels) : t(.enterStudio)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Brand()
                Spacer()
                LanguageMenu(store: store)
            }
            .padding(.leading, 82).padding(.trailing, 23).frame(height: 46)
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(t(.setupTitle)).font(.system(size: 32, weight: .bold))
                            Text(t(.setupSubtitle))
                                .font(.system(size: 16)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        OrbTrio()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SectionLabel(title: t(.setupAgents))
                            Spacer()
                            Text(t(.currentUser)).foregroundStyle(.secondary)
                        }
                        GroupCard {
                            ForEach(Agent.allCases) { agent in
                                if agent != .codex { Divider().padding(.leading, 57) }
                                clientRow(agent)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(title: t(.speechModels))
                        GroupCard {
                            HStack(spacing: 15) {
                                Toggle(t(.recommended), isOn: $models)
                                    .toggleStyle(.checkbox).labelsHidden()
                                    .disabled(!needed || store.configuring || submitted)
                                Image(systemName: "arrow.down.to.line").font(.title3)
                                Text(needed ? t(.recommended) : t(.alreadyInstalled)).font(.system(size: 16, weight: .medium))
                                Spacer()
                                if needed {
                                    Text(store.state.recommendedBytes > 0 ? t(.needed, t.bytes(store.state.recommendedBytes)) : t(.awaitVerification))
                                        .foregroundStyle(.secondary)
                                } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            }
                            .padding(.horizontal, 18).frame(height: 42)
                            Divider().padding(.leading, 56)
                            VStack(spacing: 6) {
                                ForEach(recommended) { model in
                                    HStack {
                                        Text(model.id.title)
                                        Spacer()
                                        if model.installed {
                                            FlatLabel(t(.installed), "checkmark")
                                        } else if let job = store.transfer(model.id), submitted || job.state.active || job.state == .paused {
                                            Text(job.detail(in: t)).lineLimit(1)
                                            if job.state.active {
                                                ProgressView(value: job.progress).frame(width: 62)
                                                Text("\(Int(job.progress * 100))%").monospacedDigit()
                                            }
                                        } else { Text(t(model.id.purposeKey)) }
                                    }
                                }
                            }.padding(.leading, 56).padding(.trailing, 18).padding(.vertical, 10)
                                .foregroundStyle(.secondary)
                        }
                        if let available = store.state.availableBytes, models, available < store.state.recommendedBytes + 200_000_000 {
                            Text(t(.spaceWarning, t.bytes(available))).foregroundStyle(.orange)
                        } else {
                            Text(t(.localNotice)).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button(submitted ? t(.inBackground) : t(.later)) { store.finishSetup() }
                            .disabled(store.configuring)
                        Spacer()
                        Button(title) {
                            if clients.isEmpty, !download { store.finishSetup(); return }
                            let requested = clients
                            let fetch = download
                            submitted = true
                            Task { await store.setup(clients: requested, models: fetch) }
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.configuring || !store.busyAgents.isEmpty)
                    }
                    .controlSize(.large).padding(.top, 6)
                }
                .frame(maxWidth: 690).padding(.horizontal, 40).padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: store.agentStatus, initial: true) { _, value in
            if !initialized, let codex = value[.codex] {
                if codex == .available { selected.insert(.codex) }
                initialized = true
            }
        }
    }

    private func clientRow(_ agent: Agent) -> some View {
        let status = store.agentStatus[agent] ?? .checking
        return HStack(spacing: 15) {
            Toggle(agent.name, isOn: Binding(
                get: { selected.contains(agent) || status == .configured },
                set: { if $0 { selected.insert(agent) } else { selected.remove(agent) } }))
                .toggleStyle(.checkbox).labelsHidden().disabled(status != .available || store.configuring || submitted)
            AgentBadge(isCodex: agent == .codex, size: 31)
            Text(agent.name).font(.system(size: 16, weight: .medium))
            Spacer()
            if store.busyAgents.contains(agent) { ProgressView().controlSize(.small) }
            else if let error = store.agentErrors[agent] {
                Text(error.message(in: t)).foregroundStyle(.orange).font(.callout)
            } else {
                Text(status == .available ? t(.detected) : t(status.label)).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 18).frame(minHeight: 47)
    }
}
