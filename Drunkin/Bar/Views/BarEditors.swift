import SwiftUI

struct PersonChip: View {
    var name: String
    var on: Bool
    var muted = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(on ? Theme.onAmber : (muted ? Theme.muted : Theme.cream))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(on ? Theme.amber : Theme.cream.opacity(0.08), in: Capsule())
                .overlay(Capsule().stroke(Theme.cream.opacity(on ? 0 : 0.15)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A rating's number with its word from the scale beside it: "8 Excellent".
struct RatingValue: View {
    var rating: Double?
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(rating.map { $0.formatted() } ?? "–").font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.amber)
            if let rating { Text(Flavor.ratingWord(rating)).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1).fixedSize() }
        }
        .frame(minWidth: 44, alignment: .trailing)
    }
}

/// Purchase details of one physical bottle.
struct BottleEditor: View {
    @State var bottle: BottleValue
    /// Called with the whiskey the bottle ended up on, when saving moved it (another batch).
    var onMoved: ((String) -> Void)?
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var priceText = ""
    @State private var hasPurchase = false
    @State private var purchased = Date()
    @State private var batch: Batches.Pick?
    @State private var figures = BottleFigures()

    static let sizes = [50, 200, 375, 500, 700, 750, 1000, 1140, 1750]

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Bottle") {
                        Picker("Size", selection: $bottle.sizeML) {
                            ForEach(Self.sizes, id: \.self) { Text(Flavor.sizeLabel($0)).tag($0) }
                        }
                        Picker("Status", selection: $bottle.status) {
                            ForEach(BottleState.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        if bottle.status == .open {
                            VStack(alignment: .leading, spacing: 4) {
                                LabeledContent("How full?") { Text("\(Int((bottle.fill * 100).rounded()))%").monospacedDigit().foregroundStyle(Theme.amber) }
                                Slider(value: $bottle.fill, in: 0...1, step: 0.01).accessibilityLabel("Fill level")
                            }
                        }
                    }
                    Section("Purchase") {
                        Toggle("I know when I bought it", isOn: $hasPurchase)
                        if hasPurchase { DatePicker("Bought", selection: $purchased, in: ...Date(), displayedComponents: .date) }
                        TextField("Price paid", text: $priceText).keyboardType(.decimalPad)
                        TextField("Store", text: $bottle.store)
                    }
                    if let b = Binding($batch) { BatchPickerSection(pick: b) }
                    BottleOwnSection(expr: bar.data.expressionByID[bottle.expressionID], bottle: $bottle, figures: $figures)
                    Section("Notes") {
                        TextField("Notes", text: $bottle.notes, axis: .vertical).lineLimit(2...6)
                    }
                }
                .listRowBackground(Theme.card)
            }
            .screen()
            .navigationTitle("Edit bottle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var b = bottle
                        b.price = ExpressionEditor.number(priceText)
                        b.purchasedAt = hasPurchase ? purchased : nil
                        b.settle()
                        if !Self.sizes.contains(b.sizeML) { b.sizeML = 750 }
                        figures.apply(to: &b, expr: bar.data.expressionByID[b.expressionID])
                        Batches.apply(batch, to: &b, all: bar.data.expressions)
                        let from = bottle.expressionID
                        bar.save(b)
                        if let now = bar.data.bottleByID[b.id]?.expressionID, now != from { onMoved?(now) }
                        dismiss()
                    }
                }
            }
            .onChange(of: bottle.status) { was, now in
                // Back on the shelf from finished: start from something in it.
                if now == .open && was != .open && bottle.fill <= 0 { bottle.fill = 0.5 }
                if now == .sealed { bottle.fill = 1 }
            }
            .onAppear {
                priceText = bottle.price.map { $0.formatted() } ?? ""
                hasPurchase = bottle.purchasedAt != nil
                purchased = bottle.purchasedAt ?? Date()
                if !Self.sizes.contains(bottle.sizeML) { bottle.sizeML = 750 }
                if batch == nil {
                    batch = Batches.start(bar.data.expressionByID[bottle.expressionID], bottle: bottle, all: bar.data.expressions)
                    figures = BottleFigures(bottle)
                }
            }
        }
    }
}

/// Edit a whiskey's facts, flavor and your own notes. Saving stores your
/// version, which wins over the bundled catalog on every device.
struct ExpressionEditor: View {
    @State var expr: ExpressionInfo
    var onSave: ((ExpressionInfo) -> Void)?
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var proofText = ""
    @State private var ageText = ""
    @State private var msrpText = ""
    @State private var flavor: [Double] = []
    @State private var brandName = ""

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Whiskey") {
                        TextField("Brand", text: $brandName).textInputAutocapitalization(.words)
                        TextField("Name", text: $expr.name).textInputAutocapitalization(.words)
                        Picker("Style", selection: $expr.type) {
                            ForEach(SpiritKind.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                        TextField("Proof", text: $proofText).keyboardType(.decimalPad)
                        TextField("Age in years (blank for NAS)", text: $ageText).keyboardType(.decimalPad)
                        TextField("MSRP", text: $msrpText).keyboardType(.decimalPad)
                    }
                    Section("Details") {
                        TextField("Mash bill", text: bind(\.mashBill))
                        TextField("Distillery", text: bind(\.distillery))
                        TextField("Finish (e.g. port cask)", text: bind(\.finish))
                        TextField("Batch", text: bind(\.batch))
                    }
                    Section("Tags") {
                        ForEach(Flavor.tags, id: \.key) { t in
                            Toggle(t.label, isOn: Binding(
                                get: { expr.tags?.contains(t.key) ?? false },
                                set: { on in
                                    var s = expr.tags ?? []
                                    s.removeAll { $0 == t.key }
                                    if on { s.append(t.key) }
                                    expr.tags = s.isEmpty ? nil : s
                                }
                            ))
                        }
                    }
                    Section("Flavor (0 to 5)") {
                        ForEach(Flavor.axes.indices, id: \.self) { i in
                            Stepper(value: Binding(get: { flavor[safe: i] ?? 2 }, set: { if i < flavor.count { flavor[i] = $0 } }), in: 0...5, step: 1) {
                                HStack {
                                    Text(Flavor.axes[i].label)
                                    Spacer()
                                    Text((flavor[safe: i] ?? 2).formatted()).foregroundStyle(Theme.amber).monospacedDigit()
                                }
                            }
                        }
                    }
                    Section("Your notes") {
                        TextField("Nose", text: bind(\.myNose), axis: .vertical)
                        TextField("Palate", text: bind(\.myPalate), axis: .vertical)
                        TextField("Finish", text: bind(\.myFinish), axis: .vertical)
                        TextField("Your take", text: bind(\.myTake), axis: .vertical)
                        Picker("Buy again?", selection: Binding(get: { expr.buyAgain ?? "" }, set: { expr.buyAgain = $0.isEmpty ? nil : $0 })) {
                            Text("Not sure yet").tag("")
                            ForEach(Flavor.buyAgain, id: \.key) { Text($0.label).tag($0.key) }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .screen()
            .navigationTitle(expr.name.isEmpty ? "New whiskey" : expr.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(expr.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                proofText = expr.proof.map { Flavor.proofLabel($0) } ?? ""
                ageText = expr.age.map { $0.formatted() } ?? ""
                msrpText = expr.msrp.map { $0.formatted() } ?? ""
                flavor = expr.flavorValues
                brandName = bar.data.brandByID[expr.brand]?.name ?? ""
            }
        }
    }

    private func bind(_ kp: WritableKeyPath<ExpressionInfo, String?>) -> Binding<String> {
        Binding(get: { expr[keyPath: kp] ?? "" }, set: { expr[keyPath: kp] = $0.isEmpty ? nil : $0 })
    }

    private func save() {
        var e = expr
        e.proof = Self.number(proofText)
        e.age = Self.number(ageText)
        e.msrp = Self.number(msrpText)
        if flavor != expr.flavorValues { e.flavor = flavor; e.flavorSource = "you" }
        let currentBrand = bar.data.brandByID[e.brand]?.name ?? ""
        if brandName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(currentBrand) != .orderedSame || e.brand.isEmpty {
            e.brand = bar.brandID(named: brandName)
        }
        if e.id.isEmpty { e.id = bar.newExpressionID(brand: brandName, name: e.name) }
        bar.save(e)
        onSave?(e.sanitized())
        dismiss()
    }

    static func number(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "$", with: "")
        guard !t.isEmpty else { return nil }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.number(from: t)?.doubleValue ?? Double(t.replacingOccurrences(of: ",", with: "."))
    }
}

/// Top a bottle up from another of the same whiskey, or (`blend`) pour any
/// bottle into an infinity bottle. The volume moves between the two.
struct RefillSheet: View {
    let target: BottleValue
    var blend = false
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var fromID: String?
    @State private var current: Double = 0
    @State private var to: Double = 1
    @State private var search = ""

    private var sources: [BottleValue] {
        let live = bar.data.bottles.filter { $0.id != target.id && $0.status != .empty }
        if blend {
            let words = CatalogIndex.words(search)
            var rows: [(name: String, bottle: BottleValue)] = []
            for b in live where b.expressionID != target.expressionID {
                let name = bar.data.fullName(bar.data.expressionByID[b.expressionID])
                let text = words.isEmpty ? "" : CatalogIndex.fold(name)
                if words.allSatisfy({ text.contains($0) }) { rows.append((name, b)) }
            }
            rows.sort { a, b in a.name != b.name ? a.name < b.name : a.bottle.id < b.bottle.id }
            return rows.map(\.bottle)
        }
        return live.filter { $0.expressionID == target.expressionID }
            .sorted { BarStore.levelOf($0) * Double($0.sizeML) > BarStore.levelOf($1) * Double($1.sizeML) }
    }

    var body: some View {
        let from = sources.first { $0.id == fromID } ?? (blend ? nil : sources.first)
        var t = target
        t.status = .open
        t.fill = current
        let r = from.map { PourMath.refill(target: t, source: $0, to: to) }
        return NavigationStack {
            Form {
                if let from, let r {
                    Section {
                        RefillStage(from: from, to: target, fromAfter: r.sourceFill, toNow: current, toAfter: r.ml > 0 ? r.targetFill : current, ml: r.ml)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section(blend ? "Pour from" : "Refill from") {
                    if blend { TextField("Search the shelf", text: $search) }
                    if sources.isEmpty { Text(blend ? "Nothing else on the shelf." : "No other bottle of this to refill from.").foregroundStyle(Theme.muted) }
                    ForEach(sources.prefix(40)) { b in
                        Button { fromID = b.id } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(bar.data.fullName(bar.data.expressionByID[b.expressionID])).foregroundStyle(Theme.cream)
                                    Text("\(Flavor.sizeLabel(b.sizeML)) · \(b.status == .sealed ? "sealed" : "\(Int((b.fill * 100).rounded()))%")")
                                        .font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                if b.id == from?.id { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
                Section {
                    VStack(alignment: .leading) {
                        Text("What's in it now: \(Int((current * 100).rounded()))%")
                        Slider(value: $current, in: 0...1, step: 0.01)
                    }
                    VStack(alignment: .leading) {
                        Text("Fill it to: \(Int((max(to, current) * 100).rounded()))%")
                        Slider(value: $to, in: 0...1, step: 0.01)
                    }
                } header: {
                    Text("This \(Flavor.sizeLabel(target.sizeML))")
                } footer: {
                    if let r, r.ml > 0 {
                        Text("Moves \(PourMath.ozLabel(r.ml / PourMath.mlPerOz)) (\(Int(r.ml.rounded())) ml). This bottle ends at \(Int((r.targetFill * 100).rounded()))%, the other at \(Int((r.sourceFill * 100).rounded()))%.")
                    } else {
                        Text("Nothing to move.")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .screen()
            .navigationTitle(blend ? "Pour into it" : "Refill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(blend ? "Pour" : "Refill") {
                        if let from {
                            let drift = abs(current - BarStore.levelOf(target)) > 0.005
                            bar.refill(target.id, from: from.id, to: max(to, current), current: drift ? current : nil)
                        }
                        dismiss()
                    }
                    .disabled((r?.ml ?? 0) <= 0)
                }
            }
            .onAppear {
                current = BarStore.levelOf(target)
                to = blend ? min(1, current + 44 / Double(max(target.sizeML, 1))) : 1
            }
        }
    }
}


/// The pour sheet's stage (PourSheet.jsx): the bottle at the level it will be
/// left at, the pour size, and a Glencairn filling to match.
struct PourStage: View {
    let bottle: BottleValue
    let expr: ExpressionInfo
    var oz: Double
    var style: String

    var body: some View {
        let before = BarStore.levelOf(bottle)
        let after = max(0, before - PourMath.ozToFill(oz, ml: bottle.sizeML))
        let liquid = Color(hexString: Flavor.liquidHex(expr)) ?? Theme.amber
        HStack(alignment: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                BottleThumb(expr: expr, brand: nil, bottle: BottleValue(expressionID: expr.id, status: .open, fill: after, sizeML: bottle.sizeML), height: 190)
                    .shadow(color: .black.opacity(0.55), radius: 11, y: 18)
                    .animation(.easeOut(duration: 0.35), value: after)
                (Text(bottle.status == .sealed ? "Sealed" : "\(Int((before * 100).rounded()))%") + Text(" → ") + Text("\(Int((after * 100).rounded()))%").foregroundColor(Theme.amber).bold())
                    .font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                Text(Flavor.sizeLabel(bottle.sizeML)).font(.caption2).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 2) {
                Text(PourMath.ozLabel(oz).replacingOccurrences(of: " oz", with: ""))
                    .font(.display(.title2)).foregroundStyle(Theme.amber).monospacedDigit()
                Text("OZ").font(.caption2).tracking(2).foregroundStyle(Theme.muted)
                Image(systemName: "arrow.right").foregroundStyle(Theme.amber).padding(.top, 4)
            }
            .frame(width: 64)
            .padding(.bottom, 60)
            VStack(spacing: 4) {
                GlencairnView(oz: oz, liquid: liquid, rocks: style == "rocks")
                    .frame(height: 132)
                    .frame(height: 190, alignment: .bottom)
                    .animation(.easeOut(duration: 0.35), value: oz)
                Text(Flavor.styles.first { $0.key == style }?.label ?? "Neat").font(.footnote).foregroundStyle(Theme.muted)
                Text(" ").font(.caption2)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 20)
        .padding(.bottom, 16)
        .padding(.horizontal, 12)
        .background(
            RadialGradient(colors: [Theme.amber.opacity(0.16), .clear], center: .bottom, startRadius: 0, endRadius: 260),
            in: RoundedRectangle(cornerRadius: 32, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).stroke(Theme.line))
    }
}

/// The refill sheet's stage (RefillSheet.jsx): the bottle it comes from and
/// the bottle it goes into, side by side at their relative sizes, with what moves.
struct RefillStage: View {
    let from: BottleValue
    let to: BottleValue
    let fromAfter: Double
    let toNow: Double
    let toAfter: Double
    let ml: Double
    @Environment(BarStore.self) private var bar

    private static let stage: CGFloat = 190

    /// The bigger bottle stands full height; the other is smaller, but gently.
    private func drawnHeight(_ ml: Int, _ big: Int) -> CGFloat {
        Self.stage * CGFloat(max(0.7, pow(Double(ml) / Double(max(big, 1)), 1.0 / 3).squareRoot()))
    }

    var body: some View {
        let big = max(from.sizeML, to.sizeML)
        HStack(alignment: .bottom, spacing: 0) {
            side(from, fill: fromAfter, height: drawnHeight(from.sizeML, big),
                 caption: Text("\(Int((BarStore.levelOf(from) * 100).rounded()))% → \(Int((fromAfter * 100).rounded()))%"))
            VStack(spacing: 2) {
                Text(PourMath.ozLabel(ml / PourMath.mlPerOz)).font(.display(.title3)).foregroundStyle(ml > 0 ? Theme.amber : Theme.muted).monospacedDigit()
                Image(systemName: "arrow.right").foregroundStyle(ml > 0 ? Theme.amber : Theme.muted).padding(.top, 4)
            }
            .frame(width: 80)
            .padding(.bottom, 60)
            side(to, fill: toAfter, height: drawnHeight(to.sizeML, big),
                 caption: Text("\(Int((toNow * 100).rounded()))% → ") + Text("\(Int((toAfter * 100).rounded()))%").foregroundColor(Theme.amber).bold())
        }
        .padding(.top, 20)
        .padding(.bottom, 16)
        .padding(.horizontal, 12)
        .background(
            RadialGradient(colors: [Theme.amber.opacity(0.16), .clear], center: .bottom, startRadius: 0, endRadius: 260),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.line))
    }

    private func side(_ b: BottleValue, fill: Double, height: CGFloat, caption: Text) -> some View {
        VStack(spacing: 4) {
            if let e = bar.data.expressionByID[b.expressionID] {
                BottleThumb(expr: e, brand: bar.data.brand(of: e), bottle: BottleValue(expressionID: e.id, status: .open, fill: fill, sizeML: b.sizeML), height: height)
                    .shadow(color: .black.opacity(0.55), radius: 11, y: 18)
                    .frame(height: Self.stage, alignment: .bottom)
                    .animation(.easeOut(duration: 0.3), value: fill)
            }
            caption.font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            Text(Flavor.sizeLabel(b.sizeML)).font(.caption2).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }
}
