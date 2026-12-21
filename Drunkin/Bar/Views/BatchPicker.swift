import SwiftUI

/// Which batch a bottle is, for a whiskey released in batches (Logic/Batches.swift):
/// every batch the catalog knows (newest first) fills in its proof, age and notes;
/// a store pick or a batch the catalog doesn't have yet takes the bottle's own.
/// Use inside a Form.
struct BatchPickerSection: View {
    @Binding var pick: Batches.Pick
    @Environment(BarStore.self) private var bar

    /// A store pick or an unlisted batch: the bottle's own proof and age.
    private var ownFigures: Bool {
        if case .batch = pick.choice { return false }
        return true
    }

    var body: some View {
        let base = bar.data.expressionByID[pick.base]
        let batches = Batches.listed(bar.data.expressions, base: base)
        let picks = Batches.arePicks(base)
        Section {
            Picker(picks ? "Pick" : "Batch", selection: $pick.choice) {
                ForEach(batches) { e in
                    Text([Batches.label(e, base: base), e.proof.map { Flavor.proofLabel($0) } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .tag(Batches.Choice.batch(e.id))
                }
                Divider()
                if picks {
                    Text("A pick not listed").tag(Batches.Choice.other)
                } else {
                    Text("Store pick or single barrel").tag(Batches.Choice.pick)
                    Text("A batch not listed").tag(Batches.Choice.other)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.amber)
            if case .batch(let id) = pick.choice, let e = bar.data.expressionByID[id], let blurb = e.blurb, !blurb.isEmpty {
                Text(blurb).font(.footnote).foregroundStyle(Theme.muted)
            }
            if pick.choice == .other {
                LabeledContent(picks ? "Cask #" : "Batch") {
                    TextField(picks ? "e.g. 27388" : "e.g. 26G", text: $pick.batch)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
            }
            if ownFigures {
                LabeledContent("Proof") {
                    TextField(batches.first?.proof.map { Flavor.proofLabel($0) } ?? "Proof", text: $pick.proof)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Age") {
                    TextField("Years", text: $pick.age)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text(picks ? "Pick" : "Batch")
        } footer: {
            switch pick.choice {
            case .pick:
                Text("Name the pick and its barrel under This bottle.")
            case .other:
                let typed = Batches.code(pick.batch)
                if !typed.isEmpty, let hit = batches.first(where: { Batches.code($0.batch) == typed }) {
                    Text("\(Batches.label(hit, base: base)) is listed: the bottle goes on it.")
                } else if picks {
                    Text("Name the pick under This bottle. The label prints this cask number.")
                } else {
                    Text("If this batch is added to the catalog later, the bottle moves to it.")
                }
            case .batch(let id):
                if let e = bar.data.expressionByID[id] { Text(Batches.figures(e)) }
            }
        }
    }
}

/// One bottle's own details: the store pick and barrel, and, for a whiskey that
/// isn't released as a catalog line, the bottle's own batch or cask, proof and age
/// (a single barrel's cask number and proof, The Reveries' single barrels). Blank
/// figures fall back to the catalog's, shown as placeholders. Use inside a Form.
struct BottleOwnSection: View {
    let expr: ExpressionInfo?
    @Binding var bottle: BottleValue
    @Binding var figures: BottleFigures
    var title = "This bottle"

    var body: some View {
        Section {
            LabeledContent("Store pick") {
                TextField("Club or shop", text: $bottle.pick).multilineTextAlignment(.trailing)
            }
            LabeledContent("Barrel") {
                TextField("Barrel number", text: $bottle.barrel).multilineTextAlignment(.trailing)
            }
            if expr?.line == nil {
                LabeledContent("Batch or cask") {
                    TextField(expr?.batch ?? "Optional", text: $figures.batch)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Proof") {
                    TextField(expr?.proof.map { Flavor.proofLabel($0) } ?? "Proof", text: $figures.proof)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Age") {
                    TextField(expr?.age.map { $0.formatted() } ?? "Years", text: $figures.age)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text(title)
        } footer: {
            if expr?.line == nil {
                Text("Leave batch, proof and age blank to use the catalog's.")
            }
        }
    }
}

/// A bottle's own batch, proof and age as typed (text, so a half-typed "12." survives).
struct BottleFigures: Hashable {
    var batch = ""
    var proof = ""
    var age = ""

    init() {}

    init(_ b: BottleValue) {
        batch = b.batch
        proof = b.proof.map { Flavor.proofLabel($0) } ?? ""
        age = b.age.map { $0.formatted(.number.grouping(.never)) } ?? ""
    }

    /// Onto a bottle of a whiskey that isn't a catalog line (a line's batch picker sets these).
    func apply(to b: inout BottleValue, expr: ExpressionInfo?) {
        guard expr?.line == nil else { return }
        let num: (String) -> Double? = { Double($0.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
        b.batch = batch.trimmingCharacters(in: .whitespaces)
        b.proof = num(proof)
        b.age = num(age)
    }
}
