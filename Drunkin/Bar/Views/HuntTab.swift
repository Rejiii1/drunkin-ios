import SwiftUI

struct HuntTab: View {
    @Environment(BarStore.self) private var bar
    @Environment(AppModel.self) private var model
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
                    EmptyNote(icon: "scope", title: found.isEmpty ? "Nothing on the hunt yet" : "Nothing left to hunt",
                              text: "Keep the unicorns, wants and maybes here, with what you'd pay and where you've seen them.",
                              action: "Add a bottle to hunt") { adding = true }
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
                                .contentShape(Rectangle())
                                .swipeActions { deleteButton(w) }
                                .contextMenu { deleteButton(w) }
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
        HStack(spacing: 12) {
            if let e = bar.data.expression(w.expressionID) {
                BottleThumb(expr: e, brand: bar.data.brand(of: e), bottle: nil, height: 48)
            } else {
                Image(systemName: "scope").font(.title3).foregroundStyle(Theme.muted).frame(width: 30, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title(w)).font(.headline).foregroundStyle(Theme.cream)
                let bits = [w.targetPrice.map { "target \($0.formatted(.currency(code: "USD")))" },
                            w.sightings.first.map { s in
                                (["seen", s.price?.formatted(.currency(code: "USD"))].compactMap { $0 } + (s.store.isEmpty ? [] : ["at \(s.store)"])).joined(separator: " ")
                            },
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
        .accessibilityAction(named: "Edit") { editing = w }
        .swipeActions { deleteButton(w) }
        .contextMenu {
            Button { editing = w } label: { Label("Edit", systemImage: "pencil") }
            Button { finding = w } label: { Label("Found it", systemImage: "checkmark.circle") }
            deleteButton(w)
        }
    }

    private func deleteButton(_ w: WishValue) -> some View {
        Button(role: .destructive) {
            bar.deleteWish(w.id)
            model.say("Off your hunt list") { bar.save(w) }
        } label: { Label("Delete", systemImage: "trash") }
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
                Group {
                    Section("What") {
                        if let e = bar.data.expression(wish.expressionID) {
                            HStack {
                                Text(bar.data.fullName(e))
                                Spacer()
                                Button("Change") { wish.expressionID = nil }
                            }
                        } else {
                            TextField("Search the catalog", text: $search)
                                .autocorrectionDisabled()
                            if search.trimmingCharacters(in: .whitespaces).count >= 2 {
                                ForEach(bar.catalogIndex.search(search, limit: 8)) { e in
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
                        .onDelete { wish.sightings.remove(atOffsets: $0) }
                        TextField("Store", text: $sightingStore)
                        TextField("Price", text: $sightingPrice).keyboardType(.decimalPad)
                        Button("Add sighting", action: addSighting)
                        .disabled(sightingStore.isEmpty && sightingPrice.isEmpty)
                    }
                    Section("Notes") { TextField("Notes", text: $wish.notes, axis: .vertical) }
                }
                .listRowBackground(Theme.card)
            }
            .screen()
            .navigationTitle("Hunt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        wish.targetPrice = ExpressionEditor.number(targetText)
                        // Typed in but not added yet: Save means keep it.
                        if !(sightingStore.isEmpty && sightingPrice.isEmpty) { addSighting() }
                        bar.save(wish)
                        dismiss()
                    }
                    .disabled(wish.expressionID == nil && wish.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { targetText = wish.targetPrice.map { $0.formatted() } ?? "" }
        }
    }

    private func addSighting() {
        wish.sightings.insert(Sighting(at: Date(), store: sightingStore, price: ExpressionEditor.number(sightingPrice)), at: 0)
        if let p = ExpressionEditor.number(sightingPrice) { wish.seenPrice = p }
        sightingStore = ""
        sightingPrice = ""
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
                Group {
                    Section {
                        Text("Nice find. It goes on the shelf, sealed.").foregroundStyle(Theme.muted)
                        TextField("Price paid", text: $priceText).keyboardType(.decimalPad)
                        TextField("Store", text: $store)
                    }
                    // hunting a whiskey released in batches: which one you found
                    if let b = Binding($batch) { BatchPickerSection(pick: b) }
                }
                .listRowBackground(Theme.card)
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

/// What an empty list says: what goes here, and the way to put something in it.
struct EmptyNote: View {
    var icon: String
    var title: String
    var text: String
    var action: String?
    var run: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(Theme.amber).accessibilityHidden(true)
            Text(title).font(.display(.title3)).foregroundStyle(Theme.cream)
            Text(text).font(.subheadline).foregroundStyle(Theme.muted)
            if let action { Button(action, action: run).buttonStyle(.primary).padding(.top, 8) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .listRowBackground(Theme.card)
    }
}
