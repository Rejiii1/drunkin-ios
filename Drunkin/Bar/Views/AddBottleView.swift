import SwiftUI

/// Add a bottle: find the whiskey in the catalog (or create one), then the
/// bottle's details.
struct AddBottleView: View {
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var chosen: ExpressionInfo?
    @State private var creating = false
    @State private var added = false

    var body: some View {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        // A whiskey released in batches is one row (its base); its batch is picked on the next step.
        let lines = Dictionary(grouping: bar.data.expressions.filter { $0.line != nil && $0.line != $0.id }, by: { $0.line ?? "" })
        let results = bar.data.expressions.filter(Batches.isListed).filter { e in
            guard !q.isEmpty else { return true }
            let batches = (lines[e.id] ?? []).map { "\($0.name) \($0.batch ?? "") \(Batches.code($0.batch))" }.joined(separator: " ")
            let hay = "\(bar.data.fullName(e)) \(e.distillery ?? "") \(batches)".lowercased()
            return q.split(separator: " ").allSatisfy { hay.contains($0) }
        }
        .sorted { bar.data.fullName($0).localizedCaseInsensitiveCompare(bar.data.fullName($1)) == .orderedAscending }
        List {
            Section {
                Button { Keyboard.hide(); creating = true } label: { Label("Not listed? Add a new whiskey", systemImage: "plus.circle") }
            }
            .listRowBackground(Theme.card)
            Section(q.isEmpty ? "Catalog" : "Matches") {
                ForEach(results.prefix(200)) { e in
                    Button { Keyboard.hide(); chosen = e } label: {
                        HStack(spacing: 12) {
                            BottleThumb(expr: e, brand: bar.data.brand(of: e), bottle: nil, height: 44)
                                .frame(width: 24)
                            VStack(alignment: .leading) {
                                Text(bar.data.fullName(e)).foregroundStyle(Theme.cream)
                                if let batches = lines[e.id] {
                                    Text("\(e.kind.label) · \(batches.count) \(Batches.arePicks(e) ? "picks" : "batches") · \(Batches.proofRange(batches)) proof").font(.caption).foregroundStyle(Theme.muted)
                                } else {
                                    Text("\(e.kind.label) · \(Flavor.proofLabel(e.proof)) proof").font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer()
                            let ids = Set([e.id] + (lines[e.id] ?? []).map(\.id))
                            let have = bar.data.bottles.filter { ids.contains($0.expressionID) && $0.status != .empty }.count
                            if have > 0 { Chip(text: "have \(have)", color: Theme.moss) }
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .listStyle(.insetGrouped)
        .screen()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the catalog")
        .navigationTitle("Add a bottle")
        .navigationBarTitleDisplayMode(.inline)
        // Leave the add screen once the sheet has gone, not while it is still
        // closing (that left the search keyboard hanging over the bar).
        .sheet(item: $chosen, onDismiss: { if added { added = false; Keyboard.hide(); dismiss() } }) { e in
            NewBottleSheet(expr: e, search: search) { added = true }
        }
        .sheet(isPresented: $creating) {
            ExpressionEditor(expr: ExpressionInfo(id: "", brand: "", name: "")) { e in
                DispatchQueue.main.async { chosen = e }
            }
        }
    }
}

struct NewBottleSheet: View {
    let expr: ExpressionInfo
    var search = ""
    var onDone: () -> Void
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var bottle = BottleValue()
    @State private var priceText = ""
    @State private var count = 1
    @State private var batch: Batches.Pick?
    @State private var figures = BottleFigures()

    /// The whiskey this bottle will be: the batch picked, else the base with the bottle's own figures.
    private var shown: ExpressionInfo {
        var b = bottle
        b.expressionID = expr.id
        figures.apply(to: &b, expr: expr)
        Batches.apply(batch, to: &b, all: bar.data.expressions)
        return Batches.withBottle(bar.data.expressionByID[b.expressionID] ?? expr, b)
    }

    var body: some View {
        let shown = self.shown
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        BottleThumb(expr: shown, brand: bar.data.brand(of: shown), bottle: bottle, height: 120)
                        VStack(alignment: .leading) {
                            Eyebrow(bar.data.brand(of: shown)?.name ?? "")
                            Text(shown.name).font(.display(.title3))
                            let batchText = shown.batch.flatMap { b in
                                b.isEmpty || Batches.code(shown.name).contains(Batches.code(b)) ? nil : Batches.name(b)
                            }
                            let facts = [batchText ?? "", Batches.figures(shown)].filter { !$0.isEmpty }
                            if !facts.isEmpty {
                                Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                if let b = Binding($batch) { BatchPickerSection(pick: b) }
                Section {
                    Picker("Status", selection: $bottle.status) {
                        Text("Sealed").tag(BottleState.sealed)
                        Text("Open").tag(BottleState.open)
                    }
                    .pickerStyle(.segmented)
                    if bottle.status == .open {
                        VStack(alignment: .leading) {
                            Text("How full? \(Int((bottle.fill * 100).rounded()))%")
                            Slider(value: $bottle.fill, in: 0.01...1, step: 0.01)
                        }
                    }
                    Picker("Size", selection: $bottle.sizeML) {
                        ForEach(BottleEditor.sizes, id: \.self) { Text(Flavor.sizeLabel($0)).tag($0) }
                    }
                    Stepper("How many: \(count)", value: $count, in: 1...12)
                }
                Section("Purchase (optional)") {
                    LabeledContent("Price paid") {
                        TextField("$", text: $priceText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Store") {
                        TextField("Where you bought it", text: $bottle.store).multilineTextAlignment(.trailing)
                    }
                }
                BottleOwnSection(expr: expr, bottle: $bottle, figures: $figures, title: "This bottle (optional)")
            }
            .screen()
            .onAppear {
                if batch == nil { batch = Batches.start(expr, all: bar.data.expressions, search: search) }
            }
            .navigationTitle("New bottle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Keyboard.hide()
                        for i in 0..<count {
                            var b = bottle
                            b.id = UUID().uuidString
                            b.expressionID = expr.id
                            figures.apply(to: &b, expr: expr)
                            Batches.apply(batch, to: &b, all: bar.data.expressions)
                            b.price = ExpressionEditor.number(priceText)
                            b.purchasedAt = Date()
                            if i > 0 { b.status = .sealed; b.fill = 1 }
                            if b.status == .open { b.openedAt = Date() }
                            bar.save(b)
                        }
                        onDone()
                        dismiss()
                    }
                }
            }
        }
    }
}

enum Keyboard {
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
