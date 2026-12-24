import SwiftUI

/// Add a bottle: find the whiskey in the catalog (or create one), then the
/// bottle's details.
struct AddBottleView: View {
    @Environment(BarStore.self) private var bar
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search: String
    @State private var chosen: ExpressionInfo?
    @State private var creating = false
    @State private var added: String?

    init(search: String = "") { _search = State(initialValue: search) }

    var body: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let results = bar.catalogIndex.toAdd(q)
        List {
            Section {
                Button { Keyboard.hide(); creating = true } label: {
                    Label(q.isEmpty ? "Not listed? Add a new whiskey" : "Not listed? Add “\(q)”", systemImage: "plus.circle")
                }
            }
            .listRowBackground(Theme.card)
            if !results.isEmpty {
                Section(q.isEmpty ? "Catalog" : results.count == 1 ? "1 match" : "\(results.count) matches") {
                    ForEach(results) { r in
                        Button { Keyboard.hide(); chosen = r.expr } label: { CatalogRow(row: r, have: have(r)) }
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .screen()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the catalog")
        .autocorrectionDisabled()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Add a bottle")
        .navigationBarTitleDisplayMode(.inline)
        // Leave the add screen once the sheet has gone, not while it is still
        // closing (that left the search keyboard hanging over the bar).
        .sheet(item: $chosen, onDismiss: leave) { e in
            NewBottleSheet(expr: e, search: search) { added = $0 }
        }
        .sheet(isPresented: $creating) {
            ExpressionEditor(expr: ExpressionInfo(id: "", brand: "", name: q)) { e in
                DispatchQueue.main.async { chosen = e }
            }
        }
    }

    private func have(_ r: CatalogIndex.Row) -> Int {
        ([r.expr] + r.batches).reduce(0) { n, e in n + bar.bottles(of: e.id).filter { $0.status != .empty }.count }
    }

    private func leave() {
        guard let text = added else { return }
        added = nil
        Keyboard.hide()
        dismiss()
        model.say(text)
    }
}

private struct CatalogRow: View {
    var row: CatalogIndex.Row
    var have: Int

    var body: some View {
        HStack(spacing: 12) {
            BottleThumb(expr: row.expr, brand: row.brand, bottle: nil, height: 48)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).foregroundStyle(Theme.cream).lineLimit(2)
                Text(row.detail).font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            if have > 0 { Chip(text: "Have \(have)", color: Theme.moss) }
        }
        .contentShape(Rectangle())
    }
}

struct NewBottleSheet: View {
    let expr: ExpressionInfo
    var search = ""
    /// Called with what was added, in words.
    var onDone: (String) -> Void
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
                Group {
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
                .listRowBackground(Theme.card)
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
                        let name = bar.data.fullName(shown)
                        bar.add((0..<count).map { i in
                            var b = bottle
                            b.id = UUID().uuidString
                            b.expressionID = expr.id
                            figures.apply(to: &b, expr: expr)
                            Batches.apply(batch, to: &b, all: bar.data.expressions)
                            b.price = ExpressionEditor.number(priceText)
                            b.purchasedAt = Date()
                            if i > 0 || b.status == .sealed { b.status = .sealed; b.fill = 1 }
                            if b.status == .open { b.openedAt = Date() }
                            return b
                        })
                        onDone(count == 1 ? "\(name) is on the shelf" : "\(count) bottles of \(name) are on the shelf")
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
