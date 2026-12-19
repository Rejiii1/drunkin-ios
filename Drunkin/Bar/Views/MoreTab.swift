import SwiftUI
import UniformTypeIdentifiers

struct MoreTab: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        NavigationStack {
            let cols = Collections.progress(bar.data)
            List {
                Section {
                    link(.cocktails, "Cocktails", "wineglass", "Recipes from your shelf and pantry")
                    link(.collections, "Collections", "medal", "\(cols.filter(\.done).count) of \(cols.count) complete · Blanton’s letters")
                    link(.insights, "Insights", "chart.bar", "House pour, ratings, flavor fingerprint")
                    link(.dead, "Dead Soldiers", "flag.checkered", "\(bar.shelf.deadSoldiers.count) finished")
                }
                .listRowBackground(Theme.card)
                Section("Your data") {
                    link(.importWeb, "Import from the web app", "square.and.arrow.down", "Bring over your shelf, log and hunt list")
                    if let data = try? bar.exportData() {
                        ShareLink(item: BarExport(data: data), preview: SharePreview("Drunkin export")) {
                            Label("Export everything", systemImage: "square.and.arrow.up")
                        }
                    }
                    Label(bar.syncsWithICloud ? "Syncing with your iCloud" : "Not syncing: sign in to iCloud to keep your bar on all your devices",
                          systemImage: bar.syncsWithICloud ? "icloud" : "icloud.slash")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                .listRowBackground(Theme.card)
                Section {
                    NavigationLink { BarSettingsView() } label: { Label("Bar settings", systemImage: "slider.horizontal.3") }
                }
                .listRowBackground(Theme.card)
                Section {
                    NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .screen()
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .barDestinations()
        }
    }

    private func link(_ r: BarRoute, _ title: String, _ icon: String, _ sub: String) -> some View {
        NavigationLink(value: r) {
            Label {
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(Theme.cream)
                    Text(sub).font(.caption).foregroundStyle(Theme.muted)
                }
            } icon: { Image(systemName: icon).foregroundStyle(Theme.amber) }
        }
    }
}

enum Collections {
    struct Item: Identifiable, Hashable {
        var expr: ExpressionInfo
        var owned: Bool
        var onShelf: Bool
        var wished: Bool
        var id: String { expr.id }
    }

    struct Progress: Identifiable, Hashable {
        var info: CollectionInfo
        var items: [Item]
        var have: Int { items.filter(\.owned).count }
        var done: Bool { !items.isEmpty && have == items.count }
        var id: String { info.id }
    }

    static func progress(_ data: BarData) -> [Progress] {
        let owned = Set(data.bottles.map(\.expressionID))
        let onShelf = Set(data.bottles.filter { $0.status != .empty }.map(\.expressionID))
        let wished = Set(data.wishes.filter { $0.foundAt == nil }.compactMap(\.expressionID))
        return data.collections.map { c in
            Progress(info: c, items: c.items.compactMap { id in
                data.expressionByID[id].map { Item(expr: $0, owned: owned.contains(id), onShelf: onShelf.contains(id), wished: wished.contains(id)) }
            })
        }
    }
}

struct CollectionsView: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        List {
            Section("Blanton’s stopper letters") {
                let mask = Array(bar.data.blantonsLetters)
                HStack(spacing: 6) {
                    ForEach(Array(Derive.blantons.enumerated()), id: \.offset) { i, ch in
                        let lit = i < mask.count && mask[i] != "."
                        Button {
                            var m = mask.count == 8 ? mask : Array("........")
                            m[i] = lit ? "." : ch
                            bar.setBlantonsLetters(String(m))
                        } label: {
                            Text(String(ch))
                                .font(.system(.title3, design: .serif).weight(.bold))
                                .frame(width: 32, height: 40)
                                .foregroundStyle(lit ? Theme.onAmber : Theme.muted)
                                .background(lit ? Theme.amber : Theme.card2, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(String(ch)) \(lit ? "collected" : "missing")")
                    }
                }
            }
            .listRowBackground(Theme.card)
            ForEach(Collections.progress(bar.data)) { c in
                Section {
                    ForEach(c.items) { it in
                        NavigationLink(value: BarRoute.expression(it.expr.id)) {
                            HStack {
                                Image(systemName: it.owned ? "checkmark.circle.fill" : (it.wished ? "scope" : "circle"))
                                    .foregroundStyle(it.owned ? Theme.moss : Theme.muted)
                                Text(it.expr.name).foregroundStyle(it.owned ? Theme.cream : Theme.muted)
                            }
                        }
                        .swipeActions {
                            if !it.owned && !it.wished {
                                Button("Hunt") {
                                    bar.save(WishValue(expressionID: it.expr.id, priority: c.info.id == "btac" ? .unicorn : .want, createdAt: Date()))
                                }
                                .tint(Theme.amber)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(c.info.name)
                        Spacer()
                        Text("\(c.have) of \(c.items.count)").foregroundStyle(c.done ? Theme.moss : Theme.muted)
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Collections")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DeadSoldiersView: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        List {
            if bar.shelf.deadSoldiers.isEmpty && bar.shelf.departed.isEmpty {
                Text("Finished bottles end up here.").foregroundStyle(Theme.muted).listRowBackground(Theme.card)
            }
            if !bar.shelf.deadSoldiers.isEmpty {
                Section("Finished") { ForEach(bar.shelf.deadSoldiers) { row($0) } }.listRowBackground(Theme.card)
            }
            if !bar.shelf.departed.isEmpty {
                Section("Moved on") { ForEach(bar.shelf.departed) { row($0) } }.listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Dead Soldiers")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ g: GoneBottle) -> some View {
        NavigationLink(value: BarRoute.expression(g.expr.id)) {
            HStack(spacing: 12) {
                BottleThumb(expr: g.expr, brand: g.brand, bottle: g.bottle, height: 48)
                VStack(alignment: .leading) {
                    Text(bar.data.fullName(g.expr)).foregroundStyle(Theme.cream)
                    Text(subtitle(g.bottle)).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private func subtitle(_ b: BottleValue) -> String {
        var parts: [String] = []
        if let x = Flavor.exits.first(where: { $0.key == b.exit }) { parts.append(x.label) }
        if let k = b.killedAt { parts.append(k.formatted(date: .abbreviated, time: .omitted)) }
        if let o = b.openedAt, let k = b.killedAt {
            let days = Int(k.timeIntervalSince(o) / 86_400)
            parts.append(days <= 1 ? "lasted a day" : "lasted \(days) days")
        }
        if !b.exitNote.isEmpty { parts.append(b.exitNote) }
        return parts.joined(separator: " · ")
    }
}

struct InsightsView: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        let i = Insights.compute(bar.data, shelf: bar.shelf)
        List {
            Section {
                HStack {
                    stat("\(i.bottles)", "bottles on the shelf")
                    stat("\(i.distilleries)", "distilleries")
                    stat("\(i.tastings)", "tastings logged")
                }
            }
            .listRowBackground(Theme.card)
            if let house = i.housePour {
                Section("House pour") {
                    NavigationLink(value: BarRoute.expression(house.id)) { Text(bar.data.fullName(house)).foregroundStyle(Theme.cream) }
                }
                .listRowBackground(Theme.card)
            }
            if !i.topRated.isEmpty {
                Section("Top rated") {
                    ForEach(i.topRated, id: \.0.id) { e, r in
                        NavigationLink(value: BarRoute.expression(e.id)) {
                            HStack {
                                Text(bar.data.fullName(e)).foregroundStyle(Theme.cream)
                                Spacer()
                                Text("★ \(r.formatted())").foregroundStyle(Theme.amber)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            Section("Flavor fingerprint") {
                FlavorRadar(values: i.fingerprint).frame(height: 220).padding(.vertical, 8)
                Text("The average flavor of what's open on your shelf.").font(.caption).foregroundStyle(Theme.muted)
            }
            .listRowBackground(Theme.card)
            Section("By style") {
                ForEach(i.byType, id: \.0) { label, n in
                    HStack { Text(label); Spacer(); Text("\(n)").foregroundStyle(Theme.muted) }
                }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack {
            Text(v).font(.numeral(.title2)).foregroundStyle(Theme.amber)
            Text(label).font(.caption2).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tasting stats only: what you've tried and how you rated it, never how much.
enum Insights {
    struct Result {
        var bottles = 0
        var distilleries = 0
        var tastings = 0
        var housePour: ExpressionInfo?
        var topRated: [(ExpressionInfo, Double)] = []
        var fingerprint: [Double] = []
        var byType: [(String, Int)] = []
    }

    static func compute(_ data: BarData, shelf: ShelfResult) -> Result {
        var r = Result()
        r.bottles = shelf.entries.count
        r.distilleries = Set(shelf.entries.compactMap { $0.expr.distillery?.lowercased() }.filter { !$0.isEmpty }).count
        r.tastings = data.myPours.count
        let stats = Derive.pourStats(data)
        if let top = stats.max(by: { $0.value.count < $1.value.count }), top.value.count >= 3 {
            r.housePour = data.expressionByID[top.key]
        }
        r.topRated = stats.compactMap { k, s in
            guard let rating = s.rating, let e = data.expressionByID[k] else { return nil }
            return (e, rating)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(5)
        .map { $0 }
        let open = shelf.entries.filter { $0.front.status == .open }.map(\.expr.flavorValues)
        r.fingerprint = (0..<Flavor.axes.count).map { i in open.isEmpty ? 0 : open.map { $0[i] }.reduce(0, +) / Double(open.count) }
        let byType = Dictionary(grouping: shelf.entries, by: { $0.expr.kind.label }).mapValues(\.count)
        r.byType = byType.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        return r
    }
}

struct ImportWebView: View {
    @Environment(BarStore.self) private var bar
    @State private var picking = false
    @State private var result: String?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text("In the Drunkin web app, open More → Settings and download the export (the .zip brings your bottle photos too; the .json works without them). Then pick it here from Files. Your bottles, tasting log, hunt list, flights, collections and edits come over. Importing the same file again updates instead of duplicating.")
                    .foregroundStyle(Theme.muted)
                Button { picking = true } label: { Label("Choose export file", systemImage: "doc") }
                    .disabled(busy)
                if let result { Text(result).foregroundStyle(Theme.cream) }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .zip]) { r in
            guard case .success(let url) = r else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            busy = true
            defer { busy = false }
            do {
                let s = try bar.importAny(Data(contentsOf: url))
                result = "Imported \(s.bottles) bottles, \(s.pours) pours, \(s.wishes) hunt entries and \(s.flights) flights." + (s.skipped > 0 ? " \(s.skipped) entries couldn't be read and were skipped." : "")
            } catch {
                result = (error as? LocalizedError)?.errorDescription ?? "Couldn't read that file."
            }
        }
    }
}

/// The whole bar as a JSON file in the web app's export shape, so it can go
/// back into the web app or into another phone.
struct BarExport: Transferable {
    var data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { e in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("drunkin-\(Date().formatted(.iso8601.year().month().day())).json")
            try e.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}


/// The web app's Settings that work without a server: look and feel, the
/// default pour and the people you pour for.
struct BarSettingsView: View {
    @Environment(BarStore.self) private var bar
    @AppStorage("bar.quality") private var quality = "auto"
    @AppStorage("bar.decor") private var decor = "auto"
    @AppStorage("bar.showcases") private var showcases = true
    @AppStorage("bar.showFPS") private var showFPS = false
    @State private var newPerson = ""

    var body: some View {
        Form {
            Section("Look & feel") {
                if BarScene.isAvailable {
                    Picker("3D quality", selection: $quality) {
                        Text("Auto").tag("auto")
                        Text("High").tag("high")
                        Text("Medium").tag("medium")
                        Text("Low").tag("low")
                    }
                    Picker("Bar decor", selection: $decor) {
                        Text("Auto").tag("auto")
                        Text("Full").tag("full")
                        Text("Some").tag("some")
                        Text("Off").tag("off")
                    }
                    Toggle("Collection showcases", isOn: $showcases)
                }
                if NativeBottleView.isAvailable {
                    Toggle("Show frame rate", isOn: $showFPS)
                }
            }
            .listRowBackground(Theme.card)
            Section {
                Picker("Default pour", selection: Binding(get: { bar.defaultPourOz }, set: { bar.defaultPourOz = $0 })) {
                    ForEach([0.5, 0.75, 1, 1.5, 2, 2.5, 3], id: \.self) { Text(PourMath.ozLabel($0)).tag($0) }
                }
            } header: {
                Text("Pouring")
            } footer: {
                Text("The size a new pour starts at. Every pour comes out of its bottle; deleting one puts it back.")
            }
            .listRowBackground(Theme.card)
            Section {
                ForEach(bar.data.people) { p in
                    HStack {
                        Text(p.name).foregroundStyle(p.hidden ? Theme.muted : Theme.cream)
                        Spacer()
                        Button(p.hidden ? "Show" : "Hide") {
                            var q = p; q.hidden.toggle(); bar.save(q)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Add someone", text: $newPerson)
                    Button("Add") {
                        let n = newPerson.trimmingCharacters(in: .whitespaces)
                        if !n.isEmpty && !bar.data.people.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
                            bar.save(PersonValue(name: n))
                        }
                        newPerson = ""
                    }
                    .disabled(newPerson.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Pouring for")
            } footer: {
                Text("Pick someone on the pour sheet when it's their glass. It still comes out of the bottle, but stays out of your stats.")
            }
            .listRowBackground(Theme.card)
        }
        .screen()
        .navigationTitle("Bar settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
