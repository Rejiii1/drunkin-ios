import SwiftUI

struct LogTab: View {
    @Environment(BarStore.self) private var bar
    @State private var editing: PourValue?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let q = search.lowercased()
            // A drink's other bottles show on its own row, not as pours of their own.
            let pours = bar.data.pours.filter { p in
                p.mixID == nil && (q.isEmpty || bar.data.fullName(bar.data.expression(bar.data.expressionID(of: p))).lowercased().contains(q)
                    || p.notes.lowercased().contains(q)
                    || Cocktails.name(of: p.cocktail, custom: bar.customCocktails).lowercased().contains(q))
            }
            let days = Dictionary(grouping: pours) { Calendar.current.startOfDay(for: $0.pouredAt) }
            List {
                if pours.isEmpty {
                    Text("Your tasting log. Open a bottle on the Bar and tap Log a pour to rate it and keep notes.")
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Theme.card)
                }
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(day.formatted(.dateTime.weekday(.wide).month().day().year())) {
                        ForEach(days[day] ?? []) { p in
                            Button { editing = p } label: { PourRow(pour: p) }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { bar.deletePour(p.id) }
                                }
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .screen()
            .searchable(text: $search, prompt: "Bottle, drink or note")
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { p in
                let b = p.bottleID.flatMap { bar.data.bottleByID[$0] } ?? BottleValue(expressionID: p.expressionID ?? "", status: .open)
                if let e = bar.data.expression(bar.data.expressionID(of: p)) {
                    PourSheet(bottle: b, expr: e, existing: p)
                }
            }
            .barDestinations()
        }
    }
}

struct HuntTab: View {
    @Environment(BarStore.self) private var bar
    @State private var adding = false
    @State private var editing: WishValue?
    @State private var finding: WishValue?
    @State private var showFound = false

    var body: some View {
        NavigationStack {
            let open = bar.data.wishes.filter { $0.foundAt == nil }
            let found = bar.data.wishes.filter { $0.foundAt != nil }.sorted { ($0.foundAt ?? .distantPast) > ($1.foundAt ?? .distantPast) }
            List {
                if open.isEmpty {
                    Text("Unicorns, wants and maybes. When you track one down, tap Found it and it goes on the shelf.")
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Theme.card)
                }
                ForEach(WishPriority.allCases) { pr in
                    let items = open.filter { $0.priority == pr }
                    if !items.isEmpty {
                        Section(pr.label) {
                            ForEach(items) { w in wishRow(w) }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                if !found.isEmpty {
                    Section {
                        if showFound {
                            ForEach(found) { w in
                                HStack {
                                    Text(title(w)).foregroundStyle(Theme.cream)
                                    Spacer()
                                    Text(w.foundAt?.formatted(date: .abbreviated, time: .omitted) ?? "").font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    } header: {
                        Button(showFound ? "Hide found (\(found.count))" : "Found (\(found.count))") { withAnimation { showFound.toggle() } }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .screen()
            .navigationTitle("Hunt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add to the hunt")
            }
            .sheet(isPresented: $adding) { WishEditor(wish: WishValue(createdAt: Date())) }
            .sheet(item: $editing) { w in WishEditor(wish: w) }
            .sheet(item: $finding) { w in FoundItSheet(wish: w) }
            .barDestinations()
        }
    }

    private func title(_ w: WishValue) -> String {
        if let e = bar.data.expression(w.expressionID) { return bar.data.fullName(e) }
        return [w.brandName, w.name].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func wishRow(_ w: WishValue) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(w)).font(.headline).foregroundStyle(Theme.cream)
                let bits = [w.targetPrice.map { "target \($0.formatted(.currency(code: "USD")))" },
                            w.sightings.first.map { s in "seen \(s.price.map { $0.formatted(.currency(code: "USD")) } ?? "")\(s.store.isEmpty ? "" : " at \(s.store)")" },
                            w.notes.isEmpty ? nil : w.notes].compactMap { $0 }
                if !bits.isEmpty { Text(bits.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Button("Found it!") { finding = w }
                .buttonStyle(.bordered)
                .tint(Theme.moss)
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = w }
        .swipeActions {
            Button("Delete", role: .destructive) { bar.deleteWish(w.id) }
        }
    }
}

struct WishEditor: View {
    @State var wish: WishValue
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var targetText = ""
    @State private var sightingStore = ""
    @State private var sightingPrice = ""
    @State private var search = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("What") {
                    if let e = bar.data.expression(wish.expressionID) {
                        HStack {
                            Text(bar.data.fullName(e))
                            Spacer()
                            Button("Change") { wish.expressionID = nil }
                        }
                    } else {
                        TextField("Search the catalog", text: $search)
                        let q = search.lowercased()
                        if q.count >= 2 {
                            // A whiskey released in batches comes before its batches, so "stagg" finds Stagg itself.
                            let hits = bar.data.expressions.filter { bar.data.fullName($0).lowercased().contains(q) }
                            ForEach((hits.filter(Batches.isListed) + hits.filter { !Batches.isListed($0) }).prefix(8)) { e in
                                Button(bar.data.fullName(e)) { wish.expressionID = e.id; search = "" }
                            }
                        }
                        TextField("Or type a brand", text: $wish.brandName)
                        TextField("and a name", text: $wish.name)
                    }
                    Picker("How bad?", selection: $wish.priority) {
                        ForEach(WishPriority.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Price") {
                    TextField("Target price", text: $targetText).keyboardType(.decimalPad)
                }
                Section("Seen it") {
                    ForEach(Array(wish.sightings.enumerated()), id: \.offset) { _, s in
                        Text([s.at?.formatted(date: .abbreviated, time: .omitted), s.store, s.price?.formatted(.currency(code: "USD"))]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                    TextField("Store", text: $sightingStore)
                    TextField("Price", text: $sightingPrice).keyboardType(.decimalPad)
                    Button("Add sighting") {
                        wish.sightings.insert(Sighting(at: Date(), store: sightingStore, price: ExpressionEditor.number(sightingPrice)), at: 0)
                        if let p = ExpressionEditor.number(sightingPrice) { wish.seenPrice = p }
                        sightingStore = ""; sightingPrice = ""
                    }
                    .disabled(sightingStore.isEmpty && sightingPrice.isEmpty)
                }
                Section("Notes") { TextField("Notes", text: $wish.notes, axis: .vertical) }
            }
            .screen()
            .navigationTitle("Hunt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        wish.targetPrice = ExpressionEditor.number(targetText)
                        bar.save(wish)
                        dismiss()
                    }
                    .disabled(wish.expressionID == nil && wish.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { targetText = wish.targetPrice.map { $0.formatted() } ?? "" }
        }
    }
}

struct FoundItSheet: View {
    let wish: WishValue
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var priceText = ""
    @State private var store = ""
    @State private var batch: Batches.Pick?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Nice find. It goes on the shelf, sealed.").foregroundStyle(Theme.muted)
                    TextField("Price paid", text: $priceText).keyboardType(.decimalPad)
                    TextField("Store", text: $store)
                }
                // hunting a whiskey released in batches: which one you found
                if let b = Binding($batch) { BatchPickerSection(pick: b) }
            }
            .onAppear {
                if batch == nil { batch = Batches.start(bar.data.expression(wish.expressionID), all: bar.data.expressions) }
            }
            .screen()
            .navigationTitle("Found it!")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("On the shelf") {
                        bar.found(wish.id, price: ExpressionEditor.number(priceText), store: store, batch: batch)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents(batch == nil ? [.medium] : [.large])
    }
}
