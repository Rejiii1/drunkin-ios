import SwiftUI

enum BarRoute: Hashable {
    case expression(String)
    case bottle(String)
    case add
    /// Add a bottle, with the catalog already searched for this.
    case addNamed(String)
    case dead
    case collections
    case insights
    case importWeb
    case flight(String)
    case cocktails
    /// A recipe, and the bottle to make it with (an expression id), if one was chosen.
    case cocktail(String, String?)
}

extension View {
    func barDestinations() -> some View {
        navigationDestination(for: BarRoute.self) { r in
            switch r {
            case .expression(let id): ExpressionDetailView(exprID: id)
            case .bottle(let id): BottleRedirect(bottleID: id)
            case .add: AddBottleView()
            case .addNamed(let q): AddBottleView(search: q)
            case .dead: DeadSoldiersView()
            case .collections: CollectionsView()
            case .insights: InsightsView()
            case .importWeb: ImportWebView()
            case .flight(let id): FlightDetailView(flightID: id)
            case .cocktails: CocktailsView()
            case .cocktail(let id, let base): RecipeView(recipeID: id, baseExprID: base)
            }
        }
    }
}

/// Opens the detail page of the expression a bottle belongs to.
struct BottleRedirect: View {
    let bottleID: String
    @Environment(BarStore.self) private var bar
    var body: some View {
        if let b = bar.data.bottleByID[bottleID] {
            ExpressionDetailView(exprID: b.expressionID)
        } else {
            ContentUnavailableView("Bottle not found", systemImage: "wineglass").screen()
        }
    }
}

struct ShelfSection: Identifiable {
    var title: String
    var entries: [ShelfEntry]
    var id: String { title }
}

enum Arrange: String, CaseIterable, Identifiable {
    case company, type, proof, fill, recent, rating
    var id: String { rawValue }
    var label: String {
        switch self {
        case .company: "Company"
        case .type: "Style"
        case .proof: "Proof"
        case .fill: "Fill"
        case .recent: "Last poured"
        case .rating: "Rating"
        }
    }

    var icon: String {
        switch self {
        case .company: "building.2"
        case .type: "square.grid.2x2"
        case .proof: "flame"
        case .fill: "drop.halffull"
        case .recent: "clock"
        case .rating: "star"
        }
    }

    func sections(_ entries: [ShelfEntry], _ data: BarData) -> [ShelfSection] {
        func grouped(_ key: (ShelfEntry) -> String, order: [String]? = nil) -> [ShelfSection] {
            let g = Dictionary(grouping: entries, by: key)
            var keys = order?.filter { g[$0] != nil } ?? []
            for k in g.keys.sorted() where !keys.contains(k) { keys.append(k) }
            return keys.map { ShelfSection(title: $0, entries: g[$0] ?? []) }
        }
        switch self {
        case .company:
            let order = data.companies.sorted { ($0.sort ?? 500, $0.name) < ($1.sort ?? 500, $1.name) }.map(\.name)
            return grouped({ $0.company?.name ?? "Other" }, order: order + ["Other"]).map { ShelfSection(title: $0.title, entries: $0.entries.sorted(by: Arrange.lineup)) }
        case .type:
            return grouped({ $0.expr.kind.label }, order: SpiritKind.allCases.map(\.label))
        case .proof:
            let bands: [(Double, Double, String)] = [(0, 90, "Under 90"), (90, 100, "90 – 99"), (100, 110, "100 – 109"), (110, 120, "110 – 119"), (120, 999, "120 +")]
            let known = bands.map { lo, hi, label in
                ShelfSection(title: label, entries: entries.filter { e in e.expr.proof.map { $0 >= lo && $0 < hi } ?? false }
                    .sorted { ($0.expr.proof ?? 0) < ($1.expr.proof ?? 0) })
            }
            let unknown = ShelfSection(title: "Proof unknown", entries: entries.filter { $0.expr.proof == nil })
            return (known + [unknown]).filter { !$0.entries.isEmpty }
        case .fill:
            let open = entries.filter { $0.front.status == .open }.sorted { $0.front.fill < $1.front.fill }
            let sealed = entries.filter { $0.front.status == .sealed }
            return [ShelfSection(title: "Open, emptiest first", entries: open), ShelfSection(title: "Sealed", entries: sealed)].filter { !$0.entries.isEmpty }
        case .recent:
            let poured = entries.filter { $0.stats?.last != nil }.sorted { ($0.stats?.last ?? .distantPast) > ($1.stats?.last ?? .distantPast) }
            let never = entries.filter { $0.stats?.last == nil }
            return [ShelfSection(title: "Last poured", entries: poured), ShelfSection(title: "Not poured yet", entries: never)].filter { !$0.entries.isEmpty }
        case .rating:
            let rated = entries.filter { $0.stats?.rating != nil }.sorted { ($0.stats?.rating ?? 0) > ($1.stats?.rating ?? 0) }
            let unrated = entries.filter { $0.stats?.rating == nil }
            return [ShelfSection(title: "Your ratings", entries: rated), ShelfSection(title: "Not rated", entries: unrated)].filter { !$0.entries.isEmpty }
        }
    }

    /// Within a company: by brand, then your own order, then batch, then name.
    static func lineup(_ a: ShelfEntry, _ b: ShelfEntry) -> Bool {
        let ab = a.brand?.name ?? "", bb = b.brand?.name ?? ""
        if ab != bb { return ab.localizedCaseInsensitiveCompare(bb) == .orderedAscending }
        let sa = a.expr.sort ?? Int.max, sb = b.expr.sort ?? Int.max
        if sa != sb { return sa < sb }
        let ba = a.expr.batch ?? "", bbt = b.expr.batch ?? ""
        if ba != bbt { return ba.localizedStandardCompare(bbt) == .orderedAscending }
        return a.expr.name.localizedCaseInsensitiveCompare(b.expr.name) == .orderedAscending
    }
}

/// Where the 3D bar is: its bays, and the one in the middle of the view. Kept
/// apart from the tab so swiping along the shelf redraws the chips and nothing else.
@MainActor @Observable
final class BarBays {
    var chips: [BarChip] = []
    var here: String?
    var focus: BarFocus?

    func go(_ key: String) {
        focus = BarFocus(key: key, token: (focus?.token ?? 0) + 1)
        here = key
    }
}

struct BarTab: View {
    @Environment(BarStore.self) private var bar
    @AppStorage("bar.arrange") private var arrange: Arrange = .company
    @AppStorage("bar.mode") private var mode = "3d"
    @AppStorage("bar.decor") private var decor = "auto"
    @AppStorage("bar.showcases") private var showcases = true
    @AppStorage("bar.quality") private var quality = "auto"
    @AppStorage("bar.showFPS") private var showFPS = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var search = ""
    @State private var path = NavigationPath()
    @State private var pourFor: ShelfEntry?
    @State private var sceneError: String?
    @State private var bays = BarBays()
    @State private var nativeFailed = false

    /// The 3D bar is a picture; VoiceOver gets the list, which it can read.
    private var show3D: Bool {
        mode == "3d" && !voiceOver && BarScene.isAvailable && sceneError == nil && !bar.shelf.entries.isEmpty
    }
    /// The native 3D bar tells the launch splash itself when it has drawn;
    /// every other way of showing the bar is ready as soon as it appears.
    private var buildsNative: Bool { show3D && NativeBackBarView.isAvailable && !nativeFailed }
    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .screen()
                .navigationTitle("The Bar")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, prompt: "Name, distillery or tasting note")
                .autocorrectionDisabled()
                .toolbar { toolbar }
                .barDestinations()
                .sheet(item: $pourFor) { e in PourSheet(bottle: e.front, expr: e.expr) }
        }
        .onAppear { if !buildsNative { LaunchGate.shared.barReady = true } }
        .onChange(of: buildsNative) { _, native in
            if !native { LaunchGate.shared.barReady = true }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !bar.shelf.entries.isEmpty {
                Menu {
                    Picker("Arrange by", selection: $arrange) {
                        ForEach(Arrange.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Arrange by")
                .accessibilityValue(arrange.label)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if BarScene.isAvailable && !bar.shelf.entries.isEmpty {
                Button {
                    mode = mode == "3d" ? "list" : "3d"
                    sceneError = nil
                    nativeFailed = false
                } label: {
                    Image(systemName: mode == "3d" ? "list.bullet" : "cube")
                }
                .accessibilityLabel(mode == "3d" ? "Show as a list" : "Show the 3D bar")
            }
            NavigationLink(value: BarRoute.add) { Image(systemName: "plus") }
                .accessibilityLabel("Add a bottle")
        }
    }

    @ViewBuilder private var content: some View {
        if bar.shelf.entries.isEmpty {
            EmptyBarView()
        } else if show3D {
            ZStack {
                scene
                // The bar stays built behind the matches, so clearing the search is instant.
                if searching {
                    ShelfList(entries: matches, arrange: nil, query: search) { pourFor = $0 }
                        .background(Theme.night)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: searching)
        } else {
            ShelfList(entries: matches, arrange: arrange, query: search) { pourFor = $0 }
        }
    }

    private var matches: [ShelfEntry] {
        searching ? bar.shelf.entries.filter { Derive.matches($0, search) } : bar.shelf.entries
    }

    /// Full screen under the bars, like the web app under its header: the
    /// scene frames the shelves between the insets.
    private var scene: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top + 48, bottom = geo.safeAreaInsets.bottom
            Group {
                if NativeBackBarView.isAvailable && !nativeFailed {
                    NativeBackBarView(data: bar.data, arrange: arrange.rawValue, decor: decor, showcases: showcases, quality: quality, showFPS: showFPS,
                                      insetTop: top, insetBottom: bottom, focus: bays.focus) { event in
                        if case .failed = event { nativeFailed = true } else { handle(event) }
                    }
                } else {
                    BarSceneView(data: bar.data, mode: .bar(arrange: arrange.rawValue, query: ""),
                                 insetTop: top, insetBottom: bottom, focus: bays.focus) { event in
                        if case .failed(let message) = event { sceneError = message } else { handle(event) }
                    }
                }
            }
            .ignoresSafeArea()
            .overlay(alignment: .top) { BayChips(bays: bays) }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func handle(_ event: BarSceneEvent) {
        switch event {
        case .select(let id): if path.isEmpty { path.append(BarRoute.expression(id)) }
        case .pour(let id): pourFor = bar.entry(id)
        case .bay(let key): bays.here = key
        case .chips(let list): if bays.chips != list { bays.chips = list }
        case .reorder(let ids): bar.setOrder(ids)
        case .failed: break
        }
    }
}

/// The shelf as a list: in sections, or (`arrange` nil) just what a search found.
private struct ShelfList: View {
    var entries: [ShelfEntry]
    var arrange: Arrange?
    var query: String
    var pour: (ShelfEntry) -> Void
    @Environment(BarStore.self) private var bar

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        List {
            if q.isEmpty { BarSummaryRow() }
            if let arrange {
                ForEach(arrange.sections(entries, bar.data)) { section in
                    Section(section.title) { rows(section.entries) }
                }
            } else if !entries.isEmpty {
                Section(entries.count == 1 ? "1 bottle" : "\(entries.count) bottles") { rows(entries) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if entries.isEmpty && !q.isEmpty {
                ContentUnavailableView {
                    Label("Not on your shelf", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing here matches “\(q)”.")
                } actions: {
                    NavigationLink("Look in the catalog", value: BarRoute.addNamed(q)).buttonStyle(.bordered).tint(Theme.amber)
                }
            }
        }
    }

    private func rows(_ list: [ShelfEntry]) -> some View {
        ForEach(list) { e in
            NavigationLink(value: BarRoute.expression(e.expr.id)) { ShelfEntryRow(entry: e) }
                .swipeActions(edge: .leading) {
                    Button { pour(e) } label: { Label("Log a pour", systemImage: "wineglass") }.tint(Theme.amber)
                }
                .contextMenu {
                    Button { pour(e) } label: { Label("Log a pour", systemImage: "wineglass") }
                }
                .listRowBackground(Theme.card)
        }
    }
}

/// The web app's bay chips: tap to swing the shelf there; the bay in the
/// middle of the view lights up as you swipe.
private struct BayChips: View {
    var bays: BarBays

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(bays.chips) { chip($0) }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 44)
            .background(LinearGradient(colors: [Theme.night.opacity(0.85), Theme.night.opacity(0)], startPoint: .top, endPoint: .bottom))
            .opacity(bays.chips.isEmpty ? 0 : 1)
            .onChange(of: bays.here) { _, key in
                guard let key else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(key, anchor: .center) }
            }
        }
        .sensoryFeedback(.selection, trigger: bays.focus?.token)
    }

    private func chip(_ c: BarChip) -> some View {
        let on = bays.here == c.key
        return Button { bays.go(c.key) } label: {
            HStack(spacing: 4) {
                if c.key == "dead" { Image(systemName: "flag.checkered").font(.caption) }
                Text(c.label)
            }
            .font(.subheadline.weight(on ? .semibold : .regular))
            .foregroundStyle(on ? Theme.amber : (c.key == "bunker" ? Theme.amber.opacity(0.8) : Theme.muted))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(on ? Theme.amber.opacity(0.12) : .clear, in: Capsule())
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(c.key)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct EmptyBarView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Logo(size: 96)
                Text("Stock the bar").font(.display(.title2)).foregroundStyle(Theme.cream)
                Text("Add what's on your shelf: hundreds of bourbons, ryes and more are already in the catalog. Coming from another phone or the Drunkin web app? Bring everything over with a backup file.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.muted)
                NavigationLink(value: BarRoute.add) { Label("Add a bottle", systemImage: "plus") }
                    .buttonStyle(.primary)
                NavigationLink(value: BarRoute.importWeb) { Label("Import a backup", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.ghost)
            }
            .padding(24)
        }
    }
}

struct BarSummaryRow: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        let entries = bar.shelf.entries
        let open = entries.filter { !$0.open.isEmpty }.count
        let sealed = entries.reduce(0) { $0 + $1.backups.count + ($1.front.status == .sealed ? 1 : 0) }
        let low = entries.filter { $0.front.status == .open && $0.front.fill <= 0.2 && $0.backups.isEmpty }.count
        HStack {
            stat(entries.count, "on the shelf")
            stat(open, "open")
            stat(sealed, "in the bunker")
            stat(low, "nearly gone")
        }
        .listRowBackground(Theme.card)
    }

    private func stat(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.numeral(.title3)).foregroundStyle(Theme.amber)
            Text(label).font(.caption2).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct ShelfEntryRow: View {
    var entry: ShelfEntry

    var body: some View {
        let e = entry.expr
        HStack(spacing: 14) {
            BottleThumb(expr: e, brand: entry.brand, bottle: entry.front, height: 64)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.brand?.name ?? "").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Text(e.name).font(.headline).foregroundStyle(Theme.cream).lineLimit(2)
                HStack(spacing: 6) {
                    Text("\(Flavor.proofLabel(e.proof)) proof").font(.caption).foregroundStyle(Theme.muted)
                    if entry.front.status == .open {
                        Chip(text: "\(Int((entry.front.fill * 100).rounded()))%", color: entry.front.fill <= 0.2 ? Theme.alert : Theme.amber)
                    } else {
                        Chip(text: "Sealed", color: Theme.brass)
                    }
                    if !entry.backups.isEmpty { Chip(text: "+\(entry.backups.count)", color: Theme.moss) }
                    if let r = entry.stats?.rating { Chip(text: "★ \(r.formatted())", color: Theme.amber) }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct Chip: View {
    var text: String
    var color: Color = Theme.amber
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}
