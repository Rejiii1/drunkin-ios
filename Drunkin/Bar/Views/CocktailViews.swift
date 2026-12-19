import SwiftUI

// Cocktails: the web app's recipe book against your shelf and pantry. Making a
// drink pours every bottle in it, each part as its own pour tied to the drink.

enum CocktailFilter: String, CaseIterable, Identifiable {
    case ready, close, all, favorites, yours
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ready: "Ready"
        case .close: "One away"
        case .all: "All"
        case .favorites: "Favorites"
        case .yours: "Yours"
        }
    }
}

struct CocktailsView: View {
    @Environment(BarStore.self) private var bar
    @AppStorage("cocktails.filter") private var filterRaw = CocktailFilter.ready.rawValue
    @AppStorage("cocktails.family") private var family = ""
    @State private var search = ""
    @State private var editing: Recipe?
    @State private var freeMix = false
    @State private var pantryOpen = false

    var body: some View {
        let menu = Cocktails.menu(bar.shelf.entries, pantry: bar.pantry, recipes: bar.allCocktails, favorites: bar.favoriteCocktails)
        let filter = CocktailFilter(rawValue: filterRaw) ?? .ready
        let shown = visible(menu, filter: filter)
        List {
            if let t = Cocktails.tonight(menu), search.isEmpty {
                Section { TonightCard(item: t) }
                    .listRowBackground(Theme.card)
            }
            Section {
                PantryRow(menu: menu) { pantryOpen = true }
                if let buy = Cocktails.bestBuy(menu) { BestBuyRow(id: buy.id, unlocks: buy.unlocks) }
                Button { freeMix = true } label: {
                    Label("Mix your own from any bottles", systemImage: "wand.and.stars")
                }
            }
            .listRowBackground(Theme.card)
            Section {
                filterBar(menu, filter: filter)
                familyChips(menu)
                if shown.isEmpty {
                    Text(filter == .ready ? "Nothing ready yet. Add what you have to the pantry, or look at what's one ingredient away." : "No drinks match.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                ForEach(shown) { m in
                    let fav = bar.favoriteCocktails.contains(m.recipe.id)
                    NavigationLink(value: BarRoute.cocktail(m.recipe.id, nil)) { MenuRow(item: m) }
                        .swipeActions(edge: .leading) {
                            Button { bar.toggleFavorite(m.recipe.id) } label: {
                                Label(fav ? "Unfavorite" : "Favorite", systemImage: fav ? "star.slash" : "star.fill")
                            }
                            .tint(Theme.amber)
                        }
                        .contextMenu {
                            Button { bar.toggleFavorite(m.recipe.id) } label: {
                                Label(fav ? "Remove from favorites" : "Add to favorites", systemImage: fav ? "star.slash" : "star")
                            }
                        }
                }
                if !shown.isEmpty && bar.favoriteCocktails.isEmpty {
                    Text("Swipe right on a drink, or tap the star on its page, to make it a favorite. Favorites stay at the top.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .screen()
        .searchable(text: $search, prompt: "Drinks, ingredients, bottles")
        .navigationTitle("Cocktails")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button { editing = Recipe.blank } label: { Label("New recipe", systemImage: "square.and.pencil") }
                Button { freeMix = true } label: { Label("Mix your own", systemImage: "wand.and.stars") }
            } label: { Image(systemName: "plus") }
        }
        .sheet(item: $editing) { r in RecipeEditor(recipe: r) }
        .sheet(isPresented: $freeMix) { MixSheet(recipe: nil, parts: [], servings: 1) }
        .sheet(isPresented: $pantryOpen) { PantryView() }
    }

    private func visible(_ menu: [MenuItem], filter: CocktailFilter) -> [MenuItem] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return menu.filter { m in
            if !family.isEmpty && m.recipe.family != family { return false }
            switch filter {
            case .ready: if !m.ready && !bar.favoriteCocktails.contains(m.recipe.id) { return false }
            case .close: if m.ready || m.bottles.isEmpty || m.missing.count > 1 { return false }
            case .all: break
            case .favorites: if !bar.favoriteCocktails.contains(m.recipe.id) { return false }
            case .yours: if !m.recipe.isCustom { return false }
            }
            guard !q.isEmpty else { return true }
            let hay = ([m.recipe.name, m.recipe.blurb] + m.recipe.spec.map { Cocktails.label($0.id) }
                + m.bottles.map { bar.data.fullName($0.entry.expr) } + m.uses.map { bar.data.fullName($0.expr) })
                .joined(separator: " ").lowercased()
            return q.split(separator: " ").allSatisfy { hay.contains($0) }
        }
    }

    private func filterBar(_ menu: [MenuItem], filter: CocktailFilter) -> some View {
        let ready = menu.filter(\.ready).count
        let options = CocktailFilter.allCases.filter { f in
            switch f {
            case .favorites: !bar.favoriteCocktails.isEmpty
            case .yours: !bar.customCocktails.isEmpty
            default: true
            }
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options) { f in
                    PersonChip(name: f == .ready ? "Ready · \(ready)" : f.label, on: f == filter) { filterRaw = f.rawValue }
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func familyChips(_ menu: [MenuItem]) -> some View {
        let fams = Cocktails.book.families.filter { f in menu.contains { !$0.bottles.isEmpty && $0.recipe.family == f.key } }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                PersonChip(name: "Everything", on: family.isEmpty, muted: true) { family = "" }
                ForEach(fams) { f in
                    PersonChip(name: f.label, on: family == f.key, muted: true) { family = family == f.key ? "" : f.key }
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
    }
}

private struct TonightCard: View {
    var item: MenuItem
    @Environment(BarStore.self) private var bar

    var body: some View {
        NavigationLink(value: BarRoute.cocktail(item.recipe.id, item.bottles.first?.entry.expr.id)) {
            HStack(spacing: 14) {
                if let b = item.bottles.first {
                    BottleThumb(expr: b.entry.expr, brand: b.entry.brand, bottle: b.entry.front, height: 84)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("TONIGHT'S COCKTAIL").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(Theme.amber)
                    Text(item.recipe.name).font(.title2.weight(.semibold)).foregroundStyle(Theme.cream)
                    Text(MenuRow.withLine(item, bar.data)).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct PantryRow: View {
    var menu: [MenuItem]
    var open: () -> Void
    @Environment(BarStore.self) private var bar

    var body: some View {
        Button(action: open) {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your pantry").foregroundStyle(Theme.cream)
                        Text(sub).font(.caption).foregroundStyle(Theme.muted)
                    }
                } icon: { Image(systemName: "basket").foregroundStyle(Theme.amber) }
                Spacer()
                Text("Edit").font(.subheadline).foregroundStyle(Theme.amber)
            }
        }
        if bar.pantry.isEmpty {
            Button {
                bar.setPantry(Set(Cocktails.book.starterPantry))
            } label: {
                Label("Start with the basics (vermouth, bitters, citrus, soda)", systemImage: "plus.circle")
                    .font(.footnote)
            }
        }
    }

    private var sub: String {
        let ready = menu.filter(\.ready).count
        return bar.pantry.isEmpty ? "Bitters, citrus, mixers… bottles on your shelf already count"
            : "\(bar.pantry.count) on hand · \(ready) of \(menu.count) drinks ready"
    }
}

private struct BestBuyRow: View {
    var id: String
    var unlocks: [String]
    @Environment(BarStore.self) private var bar

    var body: some View {
        Button { bar.togglePantry(id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Got \(Cocktails.label(id))?").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.amber)
                Text("It opens up \(list).").font(.caption).foregroundStyle(Theme.muted)
                Text(Cocktails.onShelf(id) ? "Tap to count it as on hand" : "Tap to add it to the pantry").font(.caption2).foregroundStyle(Theme.muted)
            }
        }
    }

    private var list: String {
        unlocks.count > 3 ? "\(unlocks.prefix(2).joined(separator: ", ")) and \(unlocks.count - 2) more" : unlocks.joined(separator: ", ")
    }
}

struct MenuRow: View {
    var item: MenuItem
    @Environment(BarStore.self) private var bar

    var body: some View {
        HStack(spacing: 12) {
            stack
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.recipe.name).font(.headline).foregroundStyle(Theme.cream)
                    if bar.favoriteCocktails.contains(item.recipe.id) { Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.amber) }
                    if item.recipe.isCustom { Chip(text: "yours") }
                }
                if !item.recipe.blurb.isEmpty { Text(item.recipe.blurb).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                status
            }
        }
        .opacity(item.bottles.isEmpty ? 0.6 : 1)
    }

    @ViewBuilder private var stack: some View {
        if let b = item.bottles.first {
            ZStack(alignment: .bottomTrailing) {
                BottleThumb(expr: b.entry.expr, brand: b.entry.brand, bottle: b.entry.front, height: 52)
                if !item.uses.isEmpty {
                    Text("+\(item.uses.count)").font(.caption2.weight(.bold)).foregroundStyle(.black)
                        .padding(.horizontal, 4).background(Theme.amber, in: Capsule()).offset(x: 6, y: 2)
                }
            }
            .frame(width: 40)
        } else {
            Image(systemName: "wineglass").font(.title2).foregroundStyle(Theme.muted).frame(width: 40)
        }
    }

    @ViewBuilder private var status: some View {
        if item.bottles.isEmpty {
            Text("Nothing on the shelf for it").font(.caption).foregroundStyle(Theme.muted)
        } else if item.ready {
            Text(MenuRow.withLine(item, bar.data)).font(.caption).foregroundStyle(Theme.amber.opacity(0.9)).lineLimit(1)
        } else {
            Text("Need \(item.missing.map(Cocktails.label).joined(separator: ", "))").font(.caption).foregroundStyle(.red.opacity(0.75)).lineLimit(1)
        }
    }

    static func withLine(_ m: MenuItem, _ data: BarData) -> String {
        guard let b = m.bottles.first else { return "" }
        let others = m.uses.map { $0.brand?.name ?? $0.expr.name }
        return "with \(data.fullName(b.entry.expr))" + (others.isEmpty ? "" : " + " + others.joined(separator: " + "))
    }
}

// MARK: A recipe

struct RecipeView: View {
    let recipeID: String
    let baseExprID: String?
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var base: String?
    /// Spec line index → expression id, or "" to leave it out.
    @State private var picks: [Int: String] = [:]
    @State private var servings = 1
    @State private var mixing = false
    @State private var editing: Recipe?
    @State private var confirmDelete = false

    var body: some View {
        if let r = bar.recipe(recipeID) {
            content(r)
        } else {
            ContentUnavailableView("Recipe not found", systemImage: "wineglass").screen()
        }
    }

    private func content(_ r: Recipe) -> some View {
        let entries = bar.shelf.entries.filter(Cocktails.isLive)
        let fits = Cocktails.bottles(for: r, entries, limit: 30)
        let baseEntry = fits.first { $0.entry.expr.id == base }?.entry ?? fits.first?.entry
        let parts = Cocktails.parts(r, base: baseEntry, n: servings, picks: pickEntries(entries), entries: entries)
        let missing = Cocktails.missing(r, pantry: bar.pantry, entries: entries)
        return List {
            Section { header(r) }
                .listRowBackground(Theme.card)
            Section("The base") { baseSection(r, fits: fits, chosen: baseEntry) }
                .listRowBackground(Theme.card)
            Section {
                Stepper("\(servings) \(servings == 1 ? "drink" : "drinks")", value: $servings, in: 1...8)
                ForEach(Array(r.spec.enumerated()), id: \.offset) { i, line in
                    SpecRow(line: line, index: i, servings: servings, picks: $picks, entries: entries)
                }
            } header: { Text("What goes in") } footer: {
                if !missing.isEmpty { Text("Missing \(missing.map(Cocktails.label).joined(separator: ", ")). Tap one you actually have.") }
            }
            .listRowBackground(Theme.card)
            if !r.steps.isEmpty || !r.garnish.isEmpty {
                Section("How") { steps(r) }
                    .listRowBackground(Theme.card)
            }
            Section {
                Button { mixing = true } label: {
                    Label(servings > 1 ? "Make \(servings) \(r.name)s" : "Make a \(r.name)", systemImage: "wineglass.fill")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Theme.amber).foregroundStyle(.black)
                .disabled(parts.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(parts.isEmpty ? "Nothing on the shelf to pour it from." : "Pours from \(Set(parts.map(\.bottle.id)).count) \(Set(parts.map(\.bottle.id)).count == 1 ? "bottle" : "bottles"). You can change amounts before it's logged.")
            }
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle(r.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(r) }
        .onAppear { if base == nil { base = baseExprID } }
        .sheet(isPresented: $mixing) { MixSheet(recipe: r, parts: parts, servings: servings) }
        .sheet(item: $editing) { e in RecipeEditor(recipe: e) }
        .confirmationDialog("Delete \(r.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete recipe", role: .destructive) { bar.deleteCocktail(r.id); dismiss() }
        } message: { Text("Drinks you've logged keep their name.") }
    }

    private func pickEntries(_ entries: [ShelfEntry]) -> [Int: ShelfEntry?] {
        var out: [Int: ShelfEntry?] = [:]
        for (i, id) in picks { out[i] = id.isEmpty ? .some(nil) : .some(entries.first { $0.expr.id == id }) }
        return out
    }

    @ToolbarContentBuilder private func toolbar(_ r: Recipe) -> some ToolbarContent {
        ToolbarItem {
            Button { bar.toggleFavorite(r.id) } label: {
                Image(systemName: bar.favoriteCocktails.contains(r.id) ? "star.fill" : "star")
            }
        }
        ToolbarItem {
            Menu {
                if r.isCustom {
                    Button("Edit recipe") { editing = r }
                    Button("Delete recipe", role: .destructive) { confirmDelete = true }
                } else {
                    Button("Make a copy to tweak") {
                        var c = r
                        c.id = ""
                        c.name = "My \(r.name)"
                        editing = c
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    private func header(_ r: Recipe) -> some View {
        let made = Cocktails.made(bar.data)[r.id]
        return VStack(alignment: .leading, spacing: 6) {
            if !r.blurb.isEmpty { Text(r.blurb).foregroundStyle(Theme.cream) }
            Text([Cocktails.methodLabel(r.method), r.glass].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Theme.muted)
            if let made, let last = made.last {
                HStack(spacing: 8) {
                    Text("Last made \(last.formatted(date: .abbreviated, time: .omitted))")
                    if let rating = made.rating { Text("★ \(rating.formatted()) \(Flavor.ratingWord(rating))").foregroundStyle(Theme.amber) }
                }
                .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func baseSection(_ r: Recipe, fits: [CocktailFit], chosen: ShelfEntry?) -> some View {
        if let chosen {
            let fit = fits.first { $0.entry.expr.id == chosen.expr.id }
            HStack(spacing: 12) {
                BottleThumb(expr: chosen.expr, brand: chosen.brand, bottle: chosen.front, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bar.data.fullName(chosen.expr)).font(.headline).foregroundStyle(Theme.cream)
                    Text("\(Cocktails.ozText(r.oz * Double(servings))) · \(Flavor.proofLabel(chosen.expr.proof)) proof")
                        .font(.caption).foregroundStyle(Theme.muted)
                    if let why = fit?.why, !why.isEmpty { Text(why).font(.caption2).foregroundStyle(Theme.amber.opacity(0.85)) }
                }
            }
            if fits.count > 1 {
                Menu {
                    ForEach(fits, id: \.entry.expr.id) { f in
                        Button {
                            base = f.entry.expr.id
                        } label: {
                            Text(bar.data.fullName(f.entry.expr) + (f.nice ? "  (special)" : ""))
                        }
                    }
                } label: {
                    Label("Use another bottle (\(fits.count - 1) more fit)", systemImage: "arrow.triangle.swap").font(.subheadline)
                }
            }
        } else {
            Text("No \(r.base.prefix(2).compactMap { SpiritKind(rawValue: $0)?.label }.joined(separator: " or ").lowercased()) on the shelf.")
                .foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private func steps(_ r: Recipe) -> some View {
        ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
            HStack(alignment: .top, spacing: 10) {
                Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.amber).frame(width: 16)
                Text(s).foregroundStyle(Theme.cream)
            }
        }
        if !r.garnish.isEmpty {
            Label(r.garnish, systemImage: "leaf").font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

private struct SpecRow: View {
    var line: SpecLine
    var index: Int
    var servings: Int
    @Binding var picks: [Int: String]
    var entries: [ShelfEntry]
    @Environment(BarStore.self) private var bar

    var body: some View {
        let options = Cocktails.shelfFor(line.id, entries)
        let pours = Cocktails.pourOz(line) > 0 && Cocktails.onShelf(line.id)
        let chosenID = picks[index] ?? options.first?.expr.id ?? ""
        let chosen = options.first { $0.expr.id == chosenID }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Cocktails.amountLabel(line, n: servings))
                .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.amber)
                .frame(minWidth: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(Cocktails.lineLabel(line)).foregroundStyle(Theme.cream)
                    if line.optional { Text("optional").font(.caption2).foregroundStyle(Theme.muted) }
                }
                source(options: options, chosen: chosen, pours: pours)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func source(options: [ShelfEntry], chosen: ShelfEntry?, pours: Bool) -> some View {
        let staple = Cocktails.staples.contains(line.id) || line.id.hasPrefix("~")
        if staple {
            EmptyView()
        } else if !options.isEmpty && pours {
            Menu {
                ForEach(options) { e in
                    Button(bar.data.fullName(e.expr)) { picks[index] = e.expr.id }
                }
                Button("Leave it out", role: .destructive) { picks[index] = "" }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: chosen == nil ? "minus.circle" : "drop.fill").font(.caption2)
                    Text(chosen.map { bar.data.fullName($0.expr) } ?? "Left out").lineLimit(1)
                    if options.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.caption2) }
                }
                .font(.caption).foregroundStyle(chosen == nil ? Theme.muted : Theme.amber)
            }
        } else if !options.isEmpty {
            Text("On the shelf: \(bar.data.fullName(options[0].expr))").font(.caption).foregroundStyle(Theme.muted)
        } else if bar.pantry.contains(line.id) {
            Button { bar.togglePantry(line.id) } label: {
                Label("In the pantry", systemImage: "checkmark.circle.fill").font(.caption)
            }
            .buttonStyle(.plain).foregroundStyle(.green.opacity(0.8))
        } else {
            Button { bar.togglePantry(line.id) } label: {
                Label(Cocktails.onShelf(line.id) ? "Not on the shelf · I have it" : "Not in the pantry · I have it", systemImage: "plus.circle").font(.caption)
            }
            .buttonStyle(.plain).foregroundStyle(line.optional ? Theme.muted : .red.opacity(0.8))
        }
    }
}

// MARK: Mixing

/// The last step: every bottle the drink pours from, each amount adjustable,
/// any of them skippable, more bottles addable; then who it's for, a rating,
/// notes. With no recipe it's a drink of your own, from any bottles.
struct MixSheet: View {
    let recipe: Recipe?
    let parts: [MixPart]
    let servings: Int
    var onDone: (() -> Void)?
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [MixPart] = []
    @State private var skipped: Set<String> = []
    @State private var name = ""
    @State private var saveRecipe = false
    @State private var personID: String?
    @State private var rated = false
    @State private var rating = 7.0
    @State private var notes = ""
    @State private var when = Date()
    @State private var adding = false
    @State private var dry: [BottleValue] = []
    @State private var askKill = false

    init(recipe: Recipe?, parts: [MixPart], servings: Int, onDone: (() -> Void)? = nil) {
        self.recipe = recipe
        self.parts = parts
        self.servings = servings
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Form {
                if recipe == nil { nameSection }
                bottlesSection
                Section {
                    WhoPicker(personID: $personID)
                } header: { Text("Who it's for") } footer: {
                    if personID != nil { Text("Their drink comes out of the bottles but stays out of your stats.") }
                }
                ratingSection
                Section("Notes") {
                    TextField("How it came out", text: $notes, axis: .vertical).lineLimit(2...6)
                    DatePicker("When", selection: $when, in: ...Date())
                }
            }
            .screen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Log it") { mix() }.disabled(!canMix) }
            }
            .onAppear { if rows.isEmpty { rows = parts } }
            .sheet(isPresented: $adding) {
                ShelfPicker { e in
                    rows.append(MixPart(key: "extra-\(UUID().uuidString.prefix(8))", ingredient: nil, bottle: e.front, expr: e.expr, oz: 0.5 * Double(servings)))
                }
            }
            .alert(killTitle, isPresented: $askKill) {
                Button("Kill it") {
                    for b in dry { bar.updateBottle(b.id) { $0.status = .empty; $0.fill = 0; $0.killedAt = Date() } }
                    finish()
                }
                Button("Not yet", role: .cancel) { finish() }
            } message: { Text("Moves it to Dead Soldiers.") }
        }
    }

    private var title: String {
        guard let r = recipe else { return "Mix your own" }
        return servings > 1 ? "\(servings) \(r.name)s" : r.name
    }

    private var used: [MixPart] { rows.filter { !skipped.contains($0.key) && $0.oz > 0 } }

    private var canMix: Bool {
        !used.isEmpty && (recipe != nil || !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private var nameSection: some View {
        Section {
            TextField("What are you making?", text: $name).textInputAutocapitalization(.words)
            Toggle("Save it as a recipe", isOn: $saveRecipe)
        } footer: {
            Text("Add every bottle that goes in. Each one comes down by what you pour.")
        }
    }

    private var bottlesSection: some View {
        let levels = Cocktails.levels(after: used)
        return Section {
            ForEach($rows) { $p in
                MixPartRow(part: $p, skipped: skipped.contains(p.key), level: levels[p.bottle.id]) {
                    if skipped.contains(p.key) { skipped.remove(p.key) } else { skipped.insert(p.key) }
                } remove: {
                    rows.removeAll { $0.key == p.key }
                }
            }
            Button { adding = true } label: { Label(rows.isEmpty ? "Add a bottle" : "Add another bottle", systemImage: "plus") }
        } header: { Text("Out of the bottles") } footer: {
            if !used.isEmpty {
                Text("\(Cocktails.ozText(used.reduce(0) { $0 + $1.oz })) from \(Set(used.map(\.bottle.id)).count) \(Set(used.map(\.bottle.id)).count == 1 ? "bottle" : "bottles").")
            }
        }
    }

    private var ratingSection: some View {
        Section("Rating") {
            Toggle("Rate it", isOn: $rated)
            if rated {
                HStack {
                    Slider(value: $rating, in: 1...10, step: 0.5)
                    RatingValue(rating: rating)
                }
            }
        }
    }

    private var killTitle: String {
        let names = dry.compactMap { bar.data.expression($0.expressionID).map { bar.data.fullName($0) } }
        return names.count == 1 ? "That was the last of the \(names[0]). Kill it?" : "That emptied \(names.count) bottles. Kill them?"
    }

    private func mix() {
        var cocktail = recipe?.id ?? ""
        if recipe == nil {
            let n = Sanitize.line(name, max: 60)
            cocktail = n
            if saveRecipe, let id = bar.saveCocktail(Recipe.from(name: n, parts: used, data: bar.data, shelf: bar.shelf.entries)) {
                cocktail = id
            }
        }
        let parts = used.map { (bottleID: $0.bottle.id, oz: $0.oz) }
        guard let out = bar.mix(cocktail: cocktail, parts: parts, rating: rated ? rating : nil, notes: notes, personID: personID, at: when) else { return }
        dry = out.dry.compactMap { bar.data.bottleByID[$0] }
        if dry.isEmpty { finish() } else { askKill = true }
    }

    private func finish() {
        dismiss()
        onDone?()
    }
}

private struct MixPartRow: View {
    @Binding var part: MixPart
    var skipped: Bool
    var level: (before: Double, after: Double)?
    var toggle: () -> Void
    var remove: () -> Void
    @Environment(BarStore.self) private var bar

    var body: some View {
        HStack(spacing: 10) {
            BottleThumb(expr: part.expr, brand: bar.data.brand(of: part.expr), bottle: shown, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(bar.data.fullName(part.expr)).font(.subheadline.weight(.medium)).foregroundStyle(Theme.cream).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(short ? .red.opacity(0.8) : Theme.muted).monospacedDigit()
                Stepper(Cocktails.ozText(part.oz), value: $part.oz, in: 0...16, step: 0.25)
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.amber)
                    .disabled(skipped)
            }
        }
        .opacity(skipped ? 0.45 : 1)
        .swipeActions {
            if part.key.hasPrefix("extra-") {
                Button("Remove", role: .destructive, action: remove)
            } else if part.key != "base" {
                Button(skipped ? "Use" : "Skip", action: toggle).tint(skipped ? .green : .gray)
            }
        }
        .contextMenu {
            if part.key != "base" { Button(skipped ? "Use it" : "Skip it", action: toggle) }
            if part.key.hasPrefix("extra-") { Button("Remove", role: .destructive, action: remove) }
        }
    }

    private var shown: BottleValue {
        var b = part.bottle
        if let level, !skipped { b.status = .open; b.fill = level.after }
        return b
    }

    private var short: Bool {
        !skipped && BarStore.levelOf(part.bottle) < PourMath.ozToFill(part.oz, ml: part.bottle.sizeML) - 0.005
    }

    private var detail: String {
        let role = part.ingredient.map { "the \(Cocktails.label($0).lowercased())" } ?? (part.key == "base" ? "the base" : "a splash")
        guard let level, !skipped else { return role + (skipped ? " · skipped" : "") }
        let was = part.bottle.status == .sealed ? "sealed" : "\(Int((level.before * 100).rounded()))%"
        return "\(role) · \(was) → \(Int((level.after * 100).rounded()))%" + (short ? " · not quite enough" : "")
    }
}

/// Pick any bottle on the shelf.
struct ShelfPicker: View {
    var pick: (ShelfEntry) -> Void
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(bar.shelf.entries.filter { Cocktails.isLive($0) && Derive.matches($0, search) }) { e in
                    Button {
                        pick(e)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            BottleThumb(expr: e.expr, brand: e.brand, bottle: e.front, height: 44)
                            VStack(alignment: .leading) {
                                Text(bar.data.fullName(e.expr)).foregroundStyle(Theme.cream)
                                Text(e.expr.kind.label).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .screen()
            .searchable(text: $search, prompt: "Bottle, brand or style")
            .navigationTitle("Add a bottle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Who a pour or a drink is for: you, someone you've poured for (most recent
/// first), or someone new (a name used before comes back rather than doubling up).
struct WhoPicker: View {
    @Binding var personID: String?
    @Environment(BarStore.self) private var bar
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        WrapLayout(spacing: 8) {
            PersonChip(name: "Me", on: personID == nil) { personID = nil }
            ForEach(people) { p in
                PersonChip(name: p.name, on: personID == p.id) { personID = personID == p.id ? nil : p.id }
            }
            if !adding {
                PersonChip(name: "+ Someone", on: false, muted: true) { adding = true }
            }
        }
        .padding(.vertical, 4)
        if adding {
            HStack {
                TextField("Their name", text: $name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(name.trimmingCharacters(in: .whitespaces).isEmpty ? "Cancel" : "Add", action: add)
                    .buttonStyle(.bordered).tint(Theme.amber)
            }
        }
    }

    private var people: [PersonValue] {
        var last: [String: Date] = [:]
        for q in bar.data.pours {
            if let id = q.personID, q.pouredAt > (last[id] ?? .distantPast) { last[id] = q.pouredAt }
        }
        return bar.data.people
            .filter { !$0.hidden || $0.id == personID }
            .sorted { a, b in
                let ta: Date = last[a.id] ?? .distantPast
                let tb: Date = last[b.id] ?? .distantPast
                return ta != tb ? ta > tb : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    private func add() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty {
            personID = bar.data.people.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.id
                ?? bar.save(PersonValue(name: n))
        }
        name = ""
        adding = false
    }
}

// MARK: Pantry

struct PantryView: View {
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let menu = Cocktails.menu(bar.shelf.entries, pantry: bar.pantry, recipes: bar.allCocktails, favorites: bar.favoriteCocktails)
            List {
                Section {
                    Text("Bottles on your shelf already count. Tick what else you keep around.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .listRowBackground(Theme.card)
                ForEach(Cocktails.book.groups) { g in
                    Section(g.label) {
                        ForEach(Cocktails.book.ingredients.filter { $0.group == g.key }) { i in
                            PantryItemRow(ingredient: i, unlocks: Cocktails.unlocks(i.id, menu))
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .screen()
            .navigationTitle("Pantry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if bar.pantry.isEmpty {
                        Button("Basics") { bar.setPantry(Set(Cocktails.book.starterPantry)) }
                    }
                }
            }
        }
    }
}

private struct PantryItemRow: View {
    var ingredient: CocktailIngredient
    var unlocks: Int
    @Environment(BarStore.self) private var bar

    var body: some View {
        let shelf = Cocktails.shelfFor(ingredient.id, bar.shelf.entries)
        let on = bar.pantry.contains(ingredient.id)
        Button { bar.togglePantry(ingredient.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ingredient.label).foregroundStyle(Theme.cream)
                    if let first = shelf.first {
                        Text("On the shelf: \(bar.data.fullName(first.expr))").font(.caption).foregroundStyle(Theme.muted)
                    } else if unlocks > 0 && !on {
                        Text("Opens up \(unlocks) \(unlocks == 1 ? "drink" : "drinks")").font(.caption).foregroundStyle(Theme.amber)
                    }
                }
                Spacer()
                Image(systemName: on || !shelf.isEmpty ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on || !shelf.isEmpty ? Theme.amber : Theme.muted)
            }
        }
        .disabled(!shelf.isEmpty && !on)
    }
}

// MARK: Your recipes

extension Recipe {
    static var blank: Recipe {
        Recipe(id: "", name: "", family: "whiskey", base: Cocktails.baseChoices[0].types, kind: nil, oz: 2, want: [:], proof: [0, 200],
               spec: [], method: "stirred", glass: "", garnish: "", steps: [], blurb: "", season: "any", custom: true)
    }

    /// A drink you mixed from bottles, as a recipe: the first bottle is the
    /// base; each other one is the shelf ingredient it stands in for, or itself.
    static func from(name: String, parts: [MixPart], data: BarData, shelf: [ShelfEntry]) -> Recipe {
        var r = Recipe.blank
        r.name = name
        guard let first = parts.first else { return r }
        r.base = Cocktails.baseChoices.first { $0.types.first == first.expr.type }?.types ?? [first.expr.type]
        r.oz = first.oz
        r.spec = parts.dropFirst().map { p in
            let entry = shelf.first { $0.expr.id == p.expr.id }
            let ing = p.ingredient ?? entry.flatMap { e in Cocktails.book.ingredients.first { $0.shelf != nil && Cocktails.shelfMatches($0.id, e) }?.id }
            return SpecLine(id: ing ?? "~" + data.fullName(p.expr), oz: p.oz, text: nil, opt: nil)
        }
        return r
    }
}

struct RecipeEditor: View {
    @State var recipe: Recipe
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var baseKey = Cocktails.baseChoices[0].key
    @State private var stepsText = ""
    @State private var addingLine = false
    @State private var lines: [EditLine] = []

    private struct EditLine: Identifiable {
        let id = UUID()
        var line: SpecLine
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $recipe.name).textInputAutocapitalization(.words)
                    TextField("One line about it", text: $recipe.blurb)
                }
                Section("Base") {
                    Picker("Spirit", selection: $baseKey) {
                        ForEach(Cocktails.baseChoices, id: \.key) { Text($0.label).tag($0.key) }
                    }
                    Stepper("Pour \(Cocktails.ozText(recipe.oz))", value: $recipe.oz, in: 0.25...4, step: 0.25)
                }
                Section {
                    ForEach($lines) { $l in LineEditor(line: $l.line) }
                        .onDelete { lines.remove(atOffsets: $0) }
                        .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
                    Button { addingLine = true } label: { Label("Add an ingredient", systemImage: "plus") }
                } header: { Text("Everything else") } footer: {
                    Text("Bottles on the shelf (vermouth, liqueurs) pour out when you make it. Bitters and citrus come from the pantry.")
                }
                Section("How") {
                    Picker("Method", selection: $recipe.method) {
                        ForEach(Cocktails.methods, id: \.key) { Text($0.label).tag($0.key) }
                    }
                    TextField("Glass", text: $recipe.glass)
                    TextField("Garnish", text: $recipe.garnish)
                    TextField("Steps, one per line", text: $stepsText, axis: .vertical).lineLimit(3...10)
                }
            }
            .screen()
            .navigationTitle(recipe.id.isEmpty ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(recipe.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                stepsText = recipe.steps.joined(separator: "\n")
                if lines.isEmpty { lines = recipe.spec.map { EditLine(line: $0) } }
                baseKey = Cocktails.baseChoices.first { $0.types == recipe.base }?.key
                    ?? Cocktails.baseChoices.first { $0.types.first == recipe.base.first }?.key ?? baseKey
            }
            .sheet(isPresented: $addingLine) {
                IngredientPicker { id in lines.append(EditLine(line: SpecLine(id: id, oz: Cocktails.onShelf(id) ? 0.75 : nil, text: Cocktails.onShelf(id) ? nil : "1", opt: nil))) }
            }
        }
    }

    private func save() {
        var r = recipe
        r.base = Cocktails.baseChoices.first { $0.key == baseKey }?.types ?? r.base
        r.spec = lines.map(\.line)
        r.steps = stepsText.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if bar.saveCocktail(r) != nil { dismiss() }
    }
}

private struct LineEditor: View {
    @Binding var line: SpecLine

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Cocktails.label(line.id)).foregroundStyle(Theme.cream)
                Spacer()
                Toggle("Optional", isOn: Binding(get: { line.optional }, set: { line.opt = $0 ? true : nil }))
                    .labelsHidden().toggleStyle(.button).font(.caption)
                    .tint(line.optional ? Theme.amber : Theme.muted)
            }
            Picker("Amount", selection: Binding(get: { line.oz != nil }, set: { measured in
                if measured { line.oz = line.oz ?? 0.75; line.text = nil } else { line.text = line.text ?? "1"; line.oz = nil }
            })) {
                Text("Ounces").tag(true)
                Text("Other").tag(false)
            }
            .pickerStyle(.segmented)
            if let oz = line.oz {
                Stepper(Cocktails.ozText(oz), value: Binding(get: { oz }, set: { line.oz = $0 }), in: 0.125...8, step: 0.125)
            } else {
                TextField("2 dashes, peel, top with…", text: Binding(get: { line.text ?? "" }, set: { line.text = $0 }))
            }
        }
        .padding(.vertical, 2)
    }
}

private struct IngredientPicker: View {
    var pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var other = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Something else") {
                    HStack {
                        TextField("Name it", text: $other)
                        Button("Add") { choose("~" + other.trimmingCharacters(in: .whitespaces)) }
                            .disabled(other.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .listRowBackground(Theme.card)
                Section("Staples") {
                    ForEach(Cocktails.staples, id: \.self) { s in row(s) }
                }
                .listRowBackground(Theme.card)
                ForEach(Cocktails.book.groups) { g in
                    let items = Cocktails.book.ingredients.filter { $0.group == g.key && matches($0.label) }
                    if !items.isEmpty {
                        Section(g.label) { ForEach(items) { row($0.id) } }
                            .listRowBackground(Theme.card)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .screen()
            .searchable(text: $search)
            .navigationTitle("Add an ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func matches(_ s: String) -> Bool { search.isEmpty || s.localizedCaseInsensitiveContains(search) }

    private func row(_ id: String) -> some View {
        Button { choose(id) } label: { Text(Cocktails.label(id)).foregroundStyle(Theme.cream) }
    }

    private func choose(_ id: String) {
        pick(id)
        dismiss()
    }
}

// MARK: On a bottle's page

/// Drinks this bottle goes in, for its page.
struct CocktailsForBottle: View {
    let entry: ShelfEntry
    @Environment(BarStore.self) private var bar

    var body: some View {
        let list = Cocktails.recipes(for: entry, pantry: bar.pantry, entries: bar.shelf.entries, recipes: bar.allCocktails, favorites: bar.favoriteCocktails, limit: 5)
        if !list.isEmpty {
            Section {
                ForEach(list, id: \.recipe.id) { x in
                    NavigationLink(value: BarRoute.cocktail(x.recipe.id, x.asBase ? entry.expr.id : nil)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(x.recipe.name).foregroundStyle(Theme.cream)
                            Text(x.missing.isEmpty ? x.why : "Need \(x.missing.map(Cocktails.label).joined(separator: ", "))")
                                .font(.caption).foregroundStyle(x.missing.isEmpty ? Theme.muted : .red.opacity(0.75)).lineLimit(1)
                        }
                    }
                }
                NavigationLink(value: BarRoute.cocktails) {
                    Text("All cocktails").font(.subheadline).foregroundStyle(Theme.amber)
                }
            } header: { Text("In a cocktail") }
            .listRowBackground(Theme.card)
        }
    }
}

/// From the pour sheet: the drinks this bottle can be the base of.
struct RecipeQuickPick: View {
    let entry: ShelfEntry
    let pick: (Recipe) -> Void
    @Environment(BarStore.self) private var bar

    var body: some View {
        let list = Cocktails.recipes(for: entry, pantry: bar.pantry, entries: bar.shelf.entries, recipes: bar.allCocktails, favorites: bar.favoriteCocktails, limit: 8)
            .filter(\.asBase)
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list, id: \.recipe.id) { x in
                        PersonChip(name: x.recipe.name, on: false, muted: !x.missing.isEmpty) { pick(x.recipe) }
                    }
                }
            }
        }
    }
}

/// On the Pick tab: tonight's cocktail and the way into the whole book.
struct CocktailPickSection: View {
    @Environment(BarStore.self) private var bar

    var body: some View {
        let menu = Cocktails.menu(bar.shelf.entries, pantry: bar.pantry, recipes: bar.allCocktails, favorites: bar.favoriteCocktails)
        Section("Or mix something") {
            if let t = Cocktails.tonight(menu) { TonightCard(item: t) }
            NavigationLink(value: BarRoute.cocktails) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cocktails").foregroundStyle(Theme.cream)
                        Text("\(menu.filter(\.ready).count) ready from your shelf and pantry").font(.caption).foregroundStyle(Theme.muted)
                    }
                } icon: { Image(systemName: "wineglass").foregroundStyle(Theme.amber) }
            }
        }
        .listRowBackground(Theme.card)
    }
}
