import SwiftUI
import ZQCore

@main
struct ZQStudioApp: App {
    @State private var store = StudioStore()
    @NSApplicationDelegateAdaptor(StudioDelegate.self) private var delegate

    var body: some Scene {
        Window("ZQStudio", id: "studio") {
            MainView(store: store)
                .ignoresSafeArea(.container, edges: .top)
                .task { await store.start() }
                .onOpenURL { url in
                    guard url.scheme == "zqstudio", url.host == "review", url.pathComponents.count == 2,
                          let key = UUID(uuidString: url.lastPathComponent) else { return }
                    store.open(key)
                }
                .handlesExternalEvents(preferring: ["review"], allowing: ["*"])
                .onChange(of: store.page) { _, _ in store.player.stop() }
                .studioAlerts(store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1040, height: 698)
        .handlesExternalEvents(matching: ["*"])
        .commands { StudioCommands(store: store) }

        Settings { SetupView(store: store).studioAlerts(store) }
            .windowResizability(.contentSize)
    }
}

@MainActor private final class StudioDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct StudioCommands: Commands {
    private var t: AppLanguage { store.language }
    let store: StudioStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(t(.review)) { openWindow(id: "studio"); store.page = .review }
                .keyboardShortcut("1")
            Button(t(.library)) { openWindow(id: "studio"); store.page = .library }
                .keyboardShortcut("2")
            Menu(t(.openNarration)) {
                ForEach(store.state.recent) { item in
                    Button(item.title.isEmpty ? t(.narration) : String(item.title.prefix(32))) { openWindow(id: "studio"); store.open(item.id) }
                }
            }.disabled(store.state.recent.isEmpty)
            Divider()
            Button(t(.exportNarration)) {
                if let take = store.state.review?.latest {
                    store.export(take.audio, filename: t(.takeFile, take.number))
                }
            }
            .keyboardShortcut("e")
            .disabled(store.state.review?.latest == nil || store.state.review?.stale == true)
        }
    }
}

extension View {
    func studioAlerts(_ store: StudioStore) -> some View {
        let t = store.language
        return self.tint(.brand)
            .environment(\.studioLanguage, t)
            .environment(\.locale, t.locale)
            .alert("ZQStudio", isPresented: Binding(get: { store.problem != nil },
                                                   set: { if !$0 { store.problem = nil } })) {
                Button(t(.ok)) { store.problem = nil }
            } message: {
                Text([store.problem?.message(in: t), store.problem?.suggestion(in: t)].compactMap { $0 }.joined(separator: "\n"))
            }
    }
}

struct MainView: View {
    @Environment(\.studioLanguage) private var t
    @Bindable var store: StudioStore

    var body: some View {
        Group {
            if store.loading {
                ProgressView(t(.opening))
            } else if let failure = store.startupFailure {
                ContentUnavailableView {
                    Label(t(.cantOpen), systemImage: "exclamationmark.triangle")
                } description: { Text(failure.message(in: t)) }
                  actions: { Button(t(.retry)) { Task { await store.start() } } }
            } else if store.onboarding {
                Onboarding(store: store)
            } else {
                VStack(spacing: 0) {
                    header
                    Divider()
                    if store.page == .library {
                        LibraryView(store: store)
                    } else if let review = store.state.review {
                        ReviewView(store: store, review: review).id(review.id)
                    } else {
                        ReadyView(store: store)
                    }
                }
                .background(Color.paper)
            }
        }
        .frame(minWidth: store.onboarding ? 720 : 850, maxWidth: .infinity,
               minHeight: 570, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 16) {
                Brand().padding(.leading, 83)
                Spacer()
                if store.page == .library {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(t(.search), text: $store.query).textFieldStyle(.plain)
                        if !store.query.isEmpty {
                            Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).accessibilityLabel(t(.clearSearch))
                        }
                    }
                    .padding(.horizontal, 10).frame(width: 175, height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
                }
                SettingsLink { Image(systemName: "gearshape").font(.system(size: 18, weight: .medium)) }
                    .buttonStyle(.plain).accessibilityLabel(t(.settings)).help(t(.settingsShortcut))
                if store.page == .review, let review = store.state.review {
                    Button(review.confirmed ? t(.approved) : t(.approve)) {
                        store.perform { try $0.confirm(review.id, expected: review.change) }
                    }
                    .disabled(review.stale || review.confirmed || store.currentJob?.state.active == true || store.comparison != nil)
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.return, modifiers: .command)
                }
            }.padding(.trailing, 19)
            Picker(t(.workspace), selection: $store.page) {
                Label(t(.review), systemImage: "headphones").tag(Page.review)
                Label(t(.library), systemImage: "bookmark").tag(Page.library)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            .frame(width: 245)
        }
        .frame(height: 55)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.68))
    }
}

private struct ReadyView: View {
    @Environment(\.studioLanguage) private var t
    let store: StudioStore
    @State private var copied = false
    private var prompt: String { t(.examplePrompt) }

    var body: some View {
        VStack(spacing: 17) {
            OrbTrio().padding(.bottom, 6)
            Text(t(.emptyTitle)).font(.system(size: 27, weight: .bold))
            Text(t(.emptyHint))
                .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(.secondary).font(.title3)
            HStack(spacing: 14) {
                SettingsLink { Text(t(.setupAll)) }
                Button(copied ? t(.copied) : t(.copyPrompt)) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(prompt, forType: .string)
                }.buttonStyle(.borderedProminent)
            }.controlSize(.large).padding(.top, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
