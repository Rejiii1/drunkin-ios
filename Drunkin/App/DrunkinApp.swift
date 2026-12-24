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
    @State private var splash = true
    @State private var gate = LaunchGate.shared
    @Environment(\.scenePhase) private var phase

    enum AppTab: Hashable { case bar, pick, log, hunt, more }

    var body: some View {
        Group {
            if model.ageConfirmed {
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
        // The launch screen's logo stays up until the bar is built and live,
        // and goes back up when the app leaves, so coming back shows it rather
        // than a stale snapshot of the last screen.
        .overlay {
            if splash {
                SplashView().transition(.opacity).zIndex(1)
            }
        }
        .task { await holdSplash() }
        // New bottles, a moment after opening so it never holds up the bar.
        .task(id: phase) {
            guard phase == .active, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            Task { await BottleLibrary.shared.refresh() }
        }
        .onChange(of: gate.barReady) { _, ready in
            if ready { liftSplash() }
        }
        .onChange(of: phase) { _, p in
            if p == .background {
                splash = true
            } else if p == .active && splash {
                Task { await holdSplash() }
            }
        }
        .onChange(of: model.openRequest) { _, id in
            guard let id else { return }
            model.openRequest = nil
            tab = .pick
            path = NavigationPath()
            path.append(Route.tastingsHome)
            path.append(Route.tasting(id))
        }
        .onOpenURL { url in
            guard model.ageConfirmed else { return }
            do {
                let id = try model.importFile(url)
                tab = .pick
                path = NavigationPath()
                path.append(Route.tastingsHome)
                path.append(Route.tasting(id))
            } catch {
                importError = (error as? LocalizedError)?.errorDescription ?? ImportError.unreadable.errorDescription
            }
        }
        .onChange(of: phase) { _, p in
            // The bar's own saves are immediate; the tastings' wait a moment.
            if p != .active { model.flush() }
        }
        .alert("Couldn't save", isPresented: Binding(get: { problem != nil }, set: { if !$0 { bar.saveError = nil; model.saveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .alert("Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }
}

extension RootView {
    fileprivate var problem: String? { bar.saveError ?? model.saveError }

    /// Lifts the splash once the bar is ready (`gate.barReady` lifts it the
    /// moment it turns true), straight away when there's no bar to wait for,
    /// and after a few seconds at most, so a slow build never strands it.
    fileprivate func holdSplash() async {
        await Task.yield()
        if gate.barReady || !model.ageConfirmed {
            liftSplash()
            return
        }
        try? await Task.sleep(for: .seconds(4))
        liftSplash()
    }

    fileprivate func liftSplash() {
        guard splash else { return }
        withAnimation(.easeOut(duration: 0.3)) { splash = false }
    }
}

/// What the launch splash waits for: the Bar tab says when it's ready to be
/// seen (the 3D bar once its first build has drawn, anything else at once).
@MainActor @Observable
final class LaunchGate {
    static let shared = LaunchGate()
    var barReady = false
}

/// The launch screen, held: the logo centered on the app's background.
struct SplashView: View {
    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            Image("LaunchLogo")
            VStack {
                Spacer()
                ProgressView().tint(Theme.muted).padding(.bottom, 80)
            }
        }
        .accessibilityLabel("Loading Drunkin")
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
    @State private var drag: CGFloat = 0

    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 12) {
                Button { tapped(toast) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: toast.undo != nil ? "checkmark.circle.fill" : toast.pourID == nil ? "info.circle.fill" : "sparkles")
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
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                if let undo = toast.undo {
                    Button {
                        withAnimation { model.toast = nil }
                        undo()
                    } label: {
                        Text("Undo").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.gold)
                            .frame(minWidth: 48, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(Theme.card2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.gold))
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 56)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .offset(y: max(0, drag))
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { drag = $0.translation.height }
                    .onEnded { g in
                        withAnimation(.snappy) {
                            if g.translation.height > 24 { model.toast = nil }
                            drag = 0
                        }
                    }
            )
            .sensoryFeedback(toast.pourID == nil ? .success : .impact, trigger: toast.id)
            .task(id: toast.id) {
                drag = 0
                AccessibilityNotification.Announcement(toast.text).post()
                try? await Task.sleep(for: .seconds(6))
                if model.toast?.id == toast.id { withAnimation { model.toast = nil } }
            }
        }
    }

    /// Goes to the pour it's about, if there is one; otherwise just puts it away.
    private func tapped(_ toast: Toast) {
        withAnimation { model.toast = nil }
        if let t = toast.tastingID, let p = toast.pourID, let tasting = model.tastings[t],
           let f = tasting.flight(containing: p) {
            // From the top each time, so tapping a few of these doesn't pile up pages.
            tab = .pick
            path = NavigationPath()
            path.append(Route.tastingsHome)
            path.append(Route.tasting(t))
            path.append(Route.flight(t, f.id, focus: p))
        }
    }
}
