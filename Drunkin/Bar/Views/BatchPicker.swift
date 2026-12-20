import SwiftUI

/// Which batch a bottle is, for a whiskey released in batches (Logic/Batches.swift):
/// every batch the catalog knows (newest first) fills in its proof, age and notes;
/// a store pick or a batch the catalog doesn't have yet takes the bottle's own.
/// Use inside a Form.
struct BatchPickerSection: View {
    @Binding var pick: Batches.Pick
    @Environment(BarStore.self) private var bar

    var body: some View {
        let batches = Batches.of(bar.data.expressions, base: pick.base)
        Section {
            Picker("Batch", selection: $pick.choice) {
                Text("Which one?").tag(Batches.Choice?.none)
                ForEach(batches) { e in
                    Text(label(e)).tag(Batches.Choice?.some(.batch(e.id)))
                }
                Text("Store pick / single barrel").tag(Batches.Choice?.some(.pick))
                Text("Other batch…").tag(Batches.Choice?.some(.other))
            }
            .pickerStyle(.navigationLink)
            if case .batch(let id)? = pick.choice, let e = bar.data.expressionByID[id] {
                let facts = [e.proof.map { "\(Flavor.proofLabel($0)) proof" }, e.age.map { "\($0.formatted()) years" }, e.blurb]
                    .compactMap { $0 }.filter { !$0.isEmpty }
                if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.muted) }
            }
            if pick.choice == .other {
                TextField("Batch (e.g. 26G)", text: $pick.batch).textInputAutocapitalization(.characters)
            }
            if pick.choice == .pick || pick.choice == .other {
                TextField(batches.first?.proof.map { "Proof (e.g. \(Flavor.proofLabel($0)))" } ?? "Proof", text: $pick.proof)
                    .keyboardType(.decimalPad)
                TextField("Age in years", text: $pick.age).keyboardType(.decimalPad)
            }
        } header: {
            Text("Batch")
        } footer: {
            switch pick.choice {
            case .pick?: Text("Name the pick and the barrel below, with the store.")
            case .other?:
                let typed = Batches.code(pick.batch)
                if !typed.isEmpty, let hit = batches.first(where: { Batches.code($0.batch) == typed }) {
                    Text("\(Batches.name(hit.batch ?? "")) is in the catalog: it fills in from there.")
                } else {
                    Text("Not in the catalog yet. If it gets added, this bottle moves to it.")
                }
            default: EmptyView()
            }
        }
    }

    private func label(_ e: ExpressionInfo) -> String {
        var s = Batches.name(e.batch ?? e.name)
        if let p = e.proof { s += " · \(Flavor.proofLabel(p))" }
        if let a = e.age { s += " · \(a.formatted()) yr" }
        return s
    }
}
