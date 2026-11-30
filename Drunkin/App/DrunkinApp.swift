import SwiftUI

@main
struct DrunkinApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
        }
        .onChange(of: phase) { _, newPhase in
            model.setActive(newPhase != .background)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var tab: AppTab = .bar
    @State private var importError: String?
    @State private var bar = BarStore.shared
    @State private var showTastings = false
    @AppStorage("app.native") private var useNative = false

    enum AppTab: Hashable { case bar, pick, log, hunt, more }

    private var showTastingsInSheet: Bool { WebApp.isAvailable && !useNative }

    var body: some View {
        Group {
            if model.ageConfirmed && WebApp.isAvailable && !useNative {
                // The full web app, offline. Shake for the nearby tasting night
                // (it needs the phones at the table, which the web app can't reach).
                WebAppView()
                    .ignoresSafeArea()
                    .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in showTastings = true }
                    .sheet(isPresented: $showTastings) {
                        NavigationStack(path: $path) {
                            HomeView(path: $path)
                                .navigationDestination(for: Route.self) { $0.destination(path: $path) }
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) { Button("Close") { showTastings = false } }
                                }
                        }
                    }
            } else if model.ageConfirmed {
                TabView(selection: $tab) {
                    BarTab()
                        .tabItem { Label("Bar", systemImage: "books.vertical") }
                        .tag(AppTab.bar)
                    PickTab(path: $path)
                        .tabItem { Label("Pick", systemImage: "dice") }
                        .tag(AppTab.pick)
                    LogTab()
                        .tabItem { Label("Log", systemImage: "wineglass") }
                        .tag(AppTab.log)
                    HuntTab()
                        .tabItem { Label("Hunt", systemImage: "scope") }
                        .tag(AppTab.hunt)
                    MoreTab()
                        .tabItem { Label("More", systemImage: "ellipsis") }
                        .tag(AppTab.more)
                }
                .environment(bar)
            } else {
                AgeGateView()
            }
        }
        .overlay(alignment: .bottom) { ToastView(path: $path, tab: $tab) }
        .onChange(of: model.openRequest) { _, id in
            guard let id else { return }
            model.openRequest = nil
            tab = .pick
            showTastings = true
            path = NavigationPath()
            if !showTastingsInSheet { path.append(Route.tastingsHome) }
            path.append(Route.tasting(id))
        }
        .onOpenURL { url in
            guard model.ageConfirmed else { return }
            do {
                let id = try model.importFile(url)
                tab = .pick
                showTastings = true
                path = NavigationPath()
                if !showTastingsInSheet { path.append(Route.tastingsHome) }
                path.append(Route.tasting(id))
            } catch {
                importError = (error as? LocalizedError)?.errorDescription ?? ImportError.unreadable.errorDescription
            }
        }
        .alert("Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }
}

enum Route: Hashable {
    case tasting(UUID)
    case flight(UUID, UUID, focus: UUID?)
    case results(UUID, UUID)
    case leaderboard(UUID)
    case journal(UUID)
    case hostTools(UUID)
    case menuEditor(UUID)
    case join
    case settings
    case tastingsHome

    @ViewBuilder func destination(path: Binding<NavigationPath>) -> some View {
        switch self {
        case .tastingsHome: HomeView(path: path)
        case .tasting(let id): TastingView(tastingID: id)
        case .flight(let t, let f, let focus): FlightView(tastingID: t, flightID: f, focusPour: focus)
        case .results(let t, let f): FlightResultsView(tastingID: t, flightID: f)
        case .leaderboard(let t): LeaderboardView(tastingID: t)
        case .journal(let t): JournalView(tastingID: t)
        case .hostTools(let t): HostToolsView(tastingID: t)
        case .menuEditor(let t): MenuEditorView(tastingID: t)
        case .join: JoinView()
        case .settings: SettingsView()
        }
    }
}

struct ToastView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: NavigationPath
    @Binding var tab: RootView.AppTab

    var body: some View {
        if let toast = model.toast {
            Button {
                model.toast = nil
                if let t = toast.tastingID, let p = toast.pourID, let tasting = model.tastings[t],
                   let f = tasting.flight(containing: p) {
                    tab = .pick
                    path.append(Route.flight(t, f.id, focus: p))
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: toast.pourID == nil ? "info.circle.fill" : "sparkles")
                        .foregroundStyle(Theme.gold)
                    Text(toast.text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.cream)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if toast.pourID != nil {
                        Text("See").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding(14)
                .background(Theme.card2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.gold))
                .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 56)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: toast.id) {
                try? await Task.sleep(for: .seconds(6))
                if model.toast?.id == toast.id { withAnimation { model.toast = nil } }
            }
        }
    }
}


extension Notification.Name {
    static let deviceDidShake = Notification.Name("deviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { NotificationCenter.default.post(name: .deviceDidShake, object: nil) }
    }
}
