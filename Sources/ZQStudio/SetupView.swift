import SwiftUI
import ZQSetup
import ZQCore

struct SetupView: View {
    @Environment(\.studioLanguage) private var t
    @Bindable var store: StudioStore

    var body: some View {
        VStack(spacing: 0) {
            Picker(t(.settings), selection: $store.settingsPage) {
                Label(t(.agentSetup), systemImage: "powerplug").tag(SettingsPage.agents)
                Label(t(.localModels), systemImage: "shippingbox").tag(SettingsPage.models)
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.large)
            .frame(width: 328).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { LanguageMenu(store: store).padding(.trailing, 21) }
            Divider().padding(.horizontal, 20)
            ScrollView {
                Group {
                    if store.settingsPage == .agents { AgentSettings(store: store) }
                    else { ModelSettings(store: store) }
                }.padding(31)
            }
        }
        .frame(width: 700, height: 516)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await store.start(); await store.refresh() }
        .navigationTitle(t(.studioSettings))
    }
}

private struct AgentSettings: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    @State private var copied = false
    @State private var removing: Agent?
    @State private var replacing: Agent?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                SectionLabel(title: t(.service), subtitle: t(.configLocal))
                Spacer()
                Text(t(.currentUser)).foregroundStyle(.secondary)
            }
            GroupCard {
                ForEach(Agent.allCases) { agent in
                    if agent == .claude { Divider().padding(.leading, 72) }
                    row(agent)
                }
            }
            SectionLabel(title: t(.otherAgents)).padding(.top, 8)
            GroupCard {
                HStack(spacing: 16) {
                    Image(systemName: "curlybraces").font(.system(size: 25)).frame(width: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t(.manualSetup)).font(.title3.weight(.semibold))
                        Text(t(.localStdio)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        guard let server = store.server else { return }
                        do {
                            let config = try AgentSetup.configuration(server: server)
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(config, forType: .string)
                        } catch { store.problem = .describe(error) }
                    } label: { FlatLabel(copied ? t(.copied) : t(.copyConfig), "doc.on.doc") }
                }.padding(16)
            }
            DisclosureGroup(t(.showCommand)) {
                if let path = store.server?.path {
                    Text("'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'")
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
            FlatLabel(t(.restartHint), "info.circle")
                .foregroundStyle(.secondary)
        }
        .onAppear { store.checkAgents() }
        .confirmationDialog(t(.removeMCP, removing?.name ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { agent in
            Button(t(.remove), role: .destructive) { act(.remove, agent) }
            Button(t(.cancel), role: .cancel) {}
        } message: { _ in Text(t(.keepModels)) }
        .confirmationDialog(t(.repairMoved),
                            isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }),
                            titleVisibility: .visible, presenting: replacing) { agent in
            Button(t(.repair)) { act(.repair, agent) }
        } message: { _ in Text(store.server?.path ?? "") }
    }

    private func row(_ agent: Agent) -> some View {
        let status = store.agentStatus[agent] ?? .checking
        return HStack(spacing: 16) {
            AgentBadge(isCodex: agent == .codex, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(agent.name).font(.title3.weight(.semibold))
                HStack(spacing: 5) {
                    if status == .configured { Image(systemName: "checkmark") }
                    Text(store.agentErrors[agent]?.message(in: t) ?? t(status.label))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(store.agentErrors[agent] == nil ? Color.secondary : .orange)
            }
            Spacer()
            if store.busyAgents.contains(agent) { ProgressView().controlSize(.small) }
            else {
                HStack(spacing: 10) {
                    switch status {
                    case .available:
                        Button(t(.install)) { act(.install, agent) }.buttonStyle(.borderedProminent)
                    case .configured:
                        Button(t(.checkConfig)) { act(.inspect, agent) }
                        Button(t(.remove)) { removing = agent }
                    case .moved:
                        Button(t(.repair)) { replacing = agent }
                    case .unavailable, .unreadable:
                        Button(t(.locate)) { pick(agent) }
                        Button(t(.retry)) { act(.inspect, agent) }
                    case .conflict, .disabled: Button(t(.recheck)) { act(.inspect, agent) }
                    case .checking: ProgressView().controlSize(.small)
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 13)
    }

    private func act(_ action: AgentAction, _ agent: Agent) {
        Task { await store.agentAction(action, for: agent) }
    }

    private func pick(_ agent: Agent) {
        let chooser = NSOpenPanel()
        chooser.prompt = t(.selectCLI, agent.rawValue)
        chooser.allowsMultipleSelection = false
        chooser.showsHiddenFiles = true
        chooser.canChooseDirectories = false
        chooser.begin { result in
            guard result == .OK, let url = chooser.url else { return }
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                store.problem = StudioError("invalid_cli", StudioMessage(.executableRequired))
                return
            }
            Task { await store.agentAction(.inspect, for: agent, custom: url) }
        }
    }
}

private struct ModelSettings: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    @State private var removing: ModelInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top) {
                SectionLabel(title: t(.speechSynthesis), subtitle: t(.modelSource))
                Spacer()
                Button {
                    if let url = store.studio?.paths.models, !NSWorkspace.shared.open(url) {
                        store.problem = StudioError("folder", StudioMessage(.modelFolderError))
                    }
                } label: { FlatLabel(t(.openFolder), "folder") }
            }
            GroupCard {
                ForEach(store.state.models) { info in
                    if info.id != .design { Divider().padding(.leading, 80) }
                    modelRow(info)
                }
            }
            HStack {
                FlatLabel(t(.modelRemovalHint), "info.circle")
                Spacer()
                if let space = store.state.availableBytes { Text(t(.available, t.bytes(space))) }
            }.foregroundStyle(.secondary)
        }
        .confirmationDialog(t(.removeModel, removing?.id.title ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { model in
            Button(t(.deleteModel), role: .destructive) {
                store.perform { try $0.removeModel(model.id) }
            }
            Button(t(.cancel), role: .cancel) {}
        } message: { model in
            Text(t(.removeNotice, t(model.id.purposeKey), t.bytes(model.reclaimableBytes)))
        }
    }

    private func modelRow(_ info: ModelInfo) -> some View {
        let job = store.transfer(info.id)
        let active = job?.state.active == true || job?.state == .paused
        let busy = store.state.jobs.contains { $0.model == info.id && $0.state.active }
        let symbol = info.id == .light ? "leaf" : "waveform"
        return HStack(spacing: 15) {
            Image(systemName: symbol)
                .font(.system(size: info.id == .design ? 21 : 25, weight: .medium))
                .foregroundStyle(info.id == .design ? .indigo : Color.brand)
                .offset(x: info.id == .design ? -3 : 0, y: info.id == .design ? 2 : 0)
                .overlay(alignment: .topTrailing) {
                    if info.id == .design {
                        Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(.indigo)
                            .offset(x: 6, y: -5)
                    }
                }
                .frame(width: 52, height: 52)
                .background((info.id == .design ? Color.indigo : .brand).opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(info.id.title).font(.title3.weight(.semibold))
                Text(t(info.id.purposeKey)).foregroundStyle(.secondary)
                Text("\(info.precision) · \(t.bytes(info.bytes))").foregroundStyle(.secondary)
                if let job, active {
                    HStack {
                        ProgressView(value: job.progress).frame(maxWidth: 180)
                        Text("\(Int(job.progress * 100))%").monospacedDigit()
                    }
                    Text(job.detail(in: t)).font(.caption).foregroundStyle(.secondary)
                } else if let error = job?.failure, !info.installed {
                    Text(error.message(in: t)).foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if info.filesPresent && !info.installed {
                    Text(t(.remaining, t.bytes(info.remainingBytes))).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if info.installed {
                Text(busy ? t(.busy) : t(.installedCheck)).foregroundStyle(.secondary)
                Button { removing = info } label: { FlatLabel(t(.delete), "trash") }
                    .disabled(busy).help(busy ? t(.modelBusyHint) : t(.deleteModel))
            } else if let job, active {
                let paused = job.state == .paused
                HStack(spacing: 12) {
                    Button { store.control(job, paused ? .resume : .pause) } label: {
                        Image(systemName: paused ? "play.fill" : "pause")
                    }
                    .accessibilityLabel(paused ? t(.resumeDownload) : t(.pauseDownload)).help(paused ? t(.resumeDownload) : t(.pauseDownload))
                    Button { store.control(job, .cancel) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(t(.cancelDownload)).help(t(.cancelDownload))
                }.disabled(job.state == .pausing || job.state == .cancelling)
            } else {
                if info.filesPresent {
                    Button { removing = info } label: { Image(systemName: "trash") }
                        .help(t(.discardDownload)).accessibilityLabel(t(.discardDownload))
                }
                Button { store.download(info.id) } label: {
                    FlatLabel(info.filesPresent ? t(.resumeDownload) : t(.download), "arrow.down.to.line")
                }.buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
    }
}
