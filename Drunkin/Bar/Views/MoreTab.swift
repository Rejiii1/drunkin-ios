import SwiftUI
import UniformTypeIdentifiers

struct MoreTab: View {
    @Environment(BarStore.self) private var bar
    @State private var progress = Memo<Int, [Collections.Progress]>()

    var body: some View {
        NavigationStack {
            let cols = progress(bar.data.revision) { Collections.progress(bar.data) }
            List {
                Section {
                    link(.cocktails, "Cocktails", "wineglass", "Recipes from your shelf and pantry")
                    link(.collections, "Collections", "medal", "\(cols.filter(\.done).count) of \(cols.count) complete · Blanton’s letters")
                    link(.insights, "Insights", "chart.bar", "House pour, ratings, flavor fingerprint")
                    link(.dead, "Dead Soldiers", "flag.checkered", "\(bar.shelf.deadSoldiers.count) finished")
                }
                .listRowBackground(Theme.card)
                Section("Your data") {
                    link(.importWeb, "Import", "square.and.arrow.down", "A backup from this app, or an export from the web app")
                    ShareLink(item: BarExport(store: bar), preview: SharePreview("Drunkin backup")) {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Back up everything").foregroundStyle(Theme.cream)
                                Text("One file: bottles, photos, log, hunt list, recipes").font(.caption).foregroundStyle(Theme.muted)
                            }
                        } icon: { Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.amber) }
                    }
                    Label(bar.syncsWithICloud ? "Syncing with your iCloud" : "Not syncing: sign in to iCloud to keep your bar on all your devices",
                          systemImage: bar.syncsWithICloud ? "icloud" : "icloud.slash")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }
                .listRowBackground(Theme.card)
                Section {
                    NavigationLink { SettingsView() } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Settings").foregroundStyle(Theme.cream)
                                Text("3D bar, default pour, people, privacy, help").font(.caption).foregroundStyle(Theme.muted)
                            }
                        } icon: { Image(systemName: "gearshape").foregroundStyle(Theme.amber) }
                    }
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
    @Environment(AppModel.self) private var model

    @ViewBuilder private func huntButton(_ it: Collections.Item, in c: Collections.Progress) -> some View {
        if !it.owned && !it.wished {
            Button {
                let w = WishValue(expressionID: it.expr.id, priority: c.info.id == "btac" ? .unicorn : .want, createdAt: Date())
                bar.save(w)
                model.say("\(it.expr.name) is on your hunt list") { bar.deleteWish(w.id) }
            } label: { Label("Hunt", systemImage: "scope") }
        }
    }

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
                        .swipeActions { huntButton(it, in: c).tint(Theme.amber) }
                        .contextMenu { huntButton(it, in: c) }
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
                EmptyNote(icon: "flag.checkered", title: "No fallen yet", text: "Bottles you finish, gift, trade or sell end up here, with how long they lasted.")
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
    @State private var memo = Memo<Int, Insights.Result>()

    var body: some View {
        let i = memo(bar.data.revision) { Insights.compute(bar.data, shelf: bar.shelf) }
        List {
            if i.bottles == 0 && i.tastings == 0 {
                EmptyNote(icon: "chart.bar", title: "Nothing to show yet", text: "Add bottles and rate what you pour, and your taste takes shape here.")
            } else { sections(i) }
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func sections(_ i: Insights.Result) -> some View {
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
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
        .prefix(5)
        .map { $0 }
        let open = shelf.entries.filter { $0.front.status == .open }.map(\.expr.flavorValues)
        r.fingerprint = (0..<Flavor.axes.count).map { i in open.isEmpty ? 0 : open.map { $0[i] }.reduce(0, +) / Double(open.count) }
        let byType = Dictionary(grouping: shelf.entries, by: { $0.expr.kind.label }).mapValues(\.count)
        r.byType = byType.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }
        return r
    }
}

struct ImportWebView: View {
    @Environment(BarStore.self) private var bar
    @State private var picking = false
    @State private var result: String?
    @State private var failed = false
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text("Pick a backup made with Back up everything, or an export from the Drunkin web app (More → Settings there; the .zip brings your bottle photos too). Your bottles, tasting log, hunt list, flights, collections and edits come over. Importing the same file again updates instead of duplicating.")
                    .foregroundStyle(Theme.muted)
                Button { picking = true } label: { Label("Choose a file", systemImage: "doc") }
                    .disabled(busy)
                if busy {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Importing…").foregroundStyle(Theme.muted)
                    }
                } else if let result {
                    Label(result, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(failed ? Theme.alert : Theme.cream)
                }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .zip]) { r in
            switch r {
            case .success(let url): Task { await load(url) }
            case .failure: finish("Couldn't open that file.", failed: true)
            }
        }
    }

    private func load(_ url: URL) async {
        busy = true
        // Reading a big export can take a moment, so it doesn't hold up the screen.
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try? Data(contentsOf: url)
        }.value
        guard let data else { return finish("Couldn't read that file.", failed: true) }
        // Let the spinner draw before the merge, which has to happen here.
        try? await Task.sleep(for: .milliseconds(50))
        do {
            let s = try bar.importAny(data)
            finish("Imported \(s.bottles) bottles, \(s.pours) pours, \(s.wishes) hunt entries and \(s.flights) flights." + (s.skipped > 0 ? " \(s.skipped) entries couldn't be read and were skipped." : ""), failed: false)
        } catch {
            finish((error as? LocalizedError)?.errorDescription ?? "Couldn't read that file.", failed: true)
        }
    }

    private func finish(_ text: String, failed: Bool) {
        busy = false
        self.failed = failed
        result = text
    }
}

/// The whole bar as one JSON file, for another phone or safekeeping. It's put
/// together when it's shared, not each time the tab draws.
struct BarExport: Transferable, Sendable {
    let store: BarStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { e in
            let data = try await e.store.exportData()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("drunkin-\(Date().formatted(.iso8601.year().month().day())).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return SentTransferredFile(url)
        }
    }
}


/// The web app's Settings that work without a server: look and feel, the
/// default pour and the people you pour for. Sections of SettingsView's form.
struct BarSettingsSections: View {
    @Environment(BarStore.self) private var bar
    @AppStorage("bar.quality") private var quality = "auto"
    @AppStorage("bar.decor") private var decor = "auto"
    @AppStorage("bar.showcases") private var showcases = true
    @AppStorage("bar.showFPS") private var showFPS = false
    @State private var newPerson = ""

    var body: some View {
        Group {
            if BarScene.isAvailable || NativeBottleView.isAvailable { Section("Look & feel") {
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
            .listRowBackground(Theme.card) }
            if BottleLibrary.isAvailable { BottleLibrarySection() }
            Section {
                Picker("Default pour", selection: Binding(get: { bar.defaultPourOz }, set: { bar.defaultPourOz = $0 })) {
                    ForEach(sizes, id: \.self) { Text(PourMath.ozLabel($0)).tag($0) }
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
    }

    /// The usual sizes, and whatever it's set to now if that's another one.
    private var sizes: [Double] {
        let usual: [Double] = [0.5, 0.75, 1, 1.5, 2, 2.5, 3]
        return usual.contains(bar.defaultPourOz) ? usual : (usual + [bar.defaultPourOz]).sorted()
    }
}

/// When the bottles were last updated, and a way to look for more now.
private struct BottleLibrarySection: View {
    @Environment(BarStore.self) private var bar
    @State private var library = BottleLibrary.shared

    var body: some View {
        Section {
            LabeledContent("Whiskeys and spirits", value: bar.data.expressions.count.formatted())
            if let d = library.updated {
                LabeledContent("Last updated", value: d.formatted(date: .abbreviated, time: .shortened))
            }
            Button { Task { await library.refresh(asked: true) } } label: {
                HStack {
                    Text("Check for new bottles")
                    Spacer()
                    switch library.status {
                    case .idle: EmptyView()
                    case .checking: ProgressView()
                    case .fetching(let part): Text(part.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(Theme.muted)
                    case .upToDate: Text("Up to date").foregroundStyle(Theme.muted)
                    case .needsWiFi: Text("Waiting for Wi-Fi").foregroundStyle(Theme.muted)
                    case .failed: Text("Couldn’t check").foregroundStyle(Theme.muted)
                    }
                }
            }
            .disabled(isBusy)
        } header: {
            Text("Bottles")
        } footer: {
            Text("New bottles and redrawn labels arrive on their own when you open the app. No app update needed.")
        }
        .listRowBackground(Theme.card)
    }

    private var isBusy: Bool {
        switch library.status {
        case .checking, .fetching: true
        default: false
        }
    }
}
