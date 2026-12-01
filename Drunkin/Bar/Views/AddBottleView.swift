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
        let results = bar.data.expressions.filter { e in
            q.isEmpty || bar.data.fullName(e).lowercased().contains(q) || (e.distillery ?? "").lowercased().contains(q)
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
                                Text("\(e.kind.label) · \(Flavor.proofLabel(e.proof)) proof").font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            let have = bar.data.bottles.filter { $0.expressionID == e.id && $0.status != .empty }.count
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
            NewBottleSheet(expr: e) { added = true }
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
    var onDone: () -> Void
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var bottle = BottleValue()
    @State private var priceText = ""
    @State private var count = 1

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        BottleThumb(expr: expr, brand: bar.data.brand(of: expr), bottle: bottle, height: 120)
                        VStack(alignment: .leading) {
                            Eyebrow(bar.data.brand(of: expr)?.name ?? "")
                            Text(expr.name).font(.display(.title3))
                        }
                    }
                }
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
                    TextField("Price paid", text: $priceText).keyboardType(.decimalPad)
                    TextField("Store", text: $bottle.store)
                    TextField("Store pick", text: $bottle.pick)
                }
            }
            .screen()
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
