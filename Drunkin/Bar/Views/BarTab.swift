import SwiftUI

enum BarRoute: Hashable {
    case expression(String)
    case bottle(String)
    case add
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
            return bands.compactMap { lo, hi, label in
                let e = entries.filter { ($0.expr.proof ?? 100) >= lo && ($0.expr.proof ?? 100) < hi }
                    .sorted { ($0.expr.proof ?? 100) < ($1.expr.proof ?? 100) }
                return e.isEmpty ? nil : ShelfSection(title: label, entries: e)
            }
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

struct BarTab: View {
    @Environment(BarStore.self) private var bar
    @AppStorage("bar.arrange") private var arrange: Arrange = .company
    @State private var search = ""
    @State private var path = NavigationPath()
    @AppStorage("bar.mode") private var mode = "3d"
    @State private var pourFor: ShelfEntry?
    @State private var sceneError: String?
    @State private var chips: [BarChip] = []
    @State private var here: String?
    @State private var focus: BarFocus?
    @State private var nativeFailed = false

    private var show3D: Bool { mode == "3d" && BarScene.isAvailable && sceneError == nil && !bar.shelf.entries.isEmpty }
    /// The native 3D bar tells the launch splash itself when it has drawn;
    /// every other way of showing the bar is ready as soon as it appears.
    private var buildsNative: Bool { show3D && NativeBackBarView.isAvailable && !nativeFailed }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .screen()
                .navigationTitle("The Bar")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, prompt: "Name, distillery or tasting note")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Picker("Arrange by", selection: $arrange) {
                                ForEach(Arrange.allCases) { Text($0.label).tag($0) }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down.circle")
                        }
                        .accessibilityLabel("Arrange by")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if BarScene.isAvailable {
                            Button { mode = mode == "3d" ? "list" : "3d"; sceneError = nil } label: {
                                Image(systemName: mode == "3d" ? "list.bullet" : "cube")
                            }
                            .accessibilityLabel(mode == "3d" ? "Show as a list" : "Show the 3D bar")
                        }
                        NavigationLink(value: BarRoute.add) { Image(systemName: "plus") }
                            .accessibilityLabel("Add a bottle")
                    }
                }
                .barDestinations()
                .sheet(item: $pourFor) { e in PourSheet(bottle: e.front, expr: e.expr) }
        }
        .onAppear { if !buildsNative { LaunchGate.shared.barReady = true } }
        .onChange(of: buildsNative) { _, native in
            if !native { LaunchGate.shared.barReady = true }
        }
    }

    @ViewBuilder private var content: some View {
        let entries = bar.shelf.entries.filter { Derive.matches($0, search) }
        if bar.shelf.entries.isEmpty {
            EmptyBarView()
        } else if show3D {
            // Full screen under the bars, like the web app under its header:
            // the scene frames the shelves between the insets.
            GeometryReader { geo in
                Group {
                    if NativeBackBarView.isAvailable && !nativeFailed {
                        NativeBackBarView(data: bar.data, arrange: arrange.rawValue,
                                          insetTop: geo.safeAreaInsets.top + (chips.isEmpty ? 0 : 48), insetBottom: geo.safeAreaInsets.bottom,
                                          focus: focus, active: path.isEmpty && pourFor == nil) { event in
                            switch event {
                            case .select(let id): path.append(BarRoute.expression(id))
                            case .pour(let id): pourFor = bar.shelf.entries.first { $0.expr.id == id }
                            case .bay(let key): here = key
                            case .chips(let list): chips = list
                            case .failed: nativeFailed = true
                            case .reorder(let ids): saveOrder(ids)
                            }
                        }
                    } else {
                BarSceneView(data: bar.data, mode: .bar(arrange: arrange.rawValue, query: search),
                             insetTop: geo.safeAreaInsets.top + (chips.isEmpty ? 0 : 48), insetBottom: geo.safeAreaInsets.bottom,
                             focus: focus) { event in
                    switch event {
                    case .select(let id): path.append(BarRoute.expression(id))
                    case .pour(let id): pourFor = bar.shelf.entries.first { $0.expr.id == id }
                    case .bay(let key): here = key
                    case .chips(let list): chips = list
                    case .failed(let message): sceneError = message
                    case .reorder: break
                    }
                }
                    }
                }
                .ignoresSafeArea()
                .overlay(alignment: .top) { chipRow }
            }
        } else {
            List {
                if search.isEmpty { BarSummaryRow() }
                ForEach(arrange.sections(entries, bar.data)) { section in
                    Section(section.title) {
                        ForEach(section.entries) { e in
                            NavigationLink(value: BarRoute.expression(e.expr.id)) { ShelfEntryRow(entry: e) }
                                .swipeActions(edge: .leading) {
                                    Button { pourFor = e } label: { Label("Log a pour", systemImage: "wineglass") }.tint(Theme.amber)
                                }
                                .listRowBackground(Theme.card)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }
}

extension BarTab {
    /// Your own order for a company's bottles (the web app's shelf order: each
    /// whiskey's `sort`).
    func saveOrder(_ ids: [String]) {
        for (i, id) in ids.enumerated() {
            guard var e = bar.data.expressionByID[id], e.sort != i else { continue }
            e.sort = i
            bar.save(e)
        }
    }

    /// The web app's bay chips: tap to swing the shelf there; the bay in the
    /// middle of the view lights up as you swipe.
    var chipRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(chips) { c in
                        Button {
                            focus = BarFocus(key: c.key, token: (focus?.token ?? 0) + 1)
                            here = c.key
                        } label: {
                            HStack(spacing: 4) {
                                if c.key == "dead" { Image(systemName: "flag.checkered").font(.caption) }
                                Text(c.label)
                            }
                            .font(.subheadline.weight(here == c.key ? .semibold : .regular))
                            .foregroundStyle(here == c.key ? Theme.amber : (c.key == "bunker" ? Theme.amber.opacity(0.8) : Theme.muted))
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(here == c.key ? Theme.amber.opacity(0.12) : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(c.key)
                        .accessibilityAddTraits(here == c.key ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 44)
            .background(LinearGradient(colors: [Theme.night.opacity(0.85), Theme.night.opacity(0)], startPoint: .top, endPoint: .bottom))
            .onChange(of: here) { _, key in
                guard let key else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(key, anchor: .center) }
            }
        }
    }
}

struct EmptyBarView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Logo(size: 96)
                Text("Stock the bar").font(.display(.title2)).foregroundStyle(Theme.cream)
                Text("Add what's on your shelf: hundreds of bourbons, ryes and more are already in the catalog. Coming from the Drunkin web app? Bring everything over with its export.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.muted)
                NavigationLink(value: BarRoute.add) { Label("Add a bottle", systemImage: "plus") }
                    .buttonStyle(.primary)
                NavigationLink(value: BarRoute.importWeb) { Label("Import from the web app", systemImage: "square.and.arrow.down") }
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
