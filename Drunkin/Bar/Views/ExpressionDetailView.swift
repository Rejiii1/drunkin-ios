import SwiftUI

struct ExpressionDetailView: View {
    private let startID: String
    /// A bottle edited onto another batch takes the page with it.
    @State private var movedTo: String?
    private var exprID: String { movedTo ?? startID }

    init(exprID: String) { startID = exprID }

    @Environment(BarStore.self) private var bar
    @State private var selected: String?
    @State private var fill: Double = 1
    @State private var pouring = false
    @State private var editingExpr = false
    @State private var editingBottle: BottleValue?
    @State private var exiting = false
    @State private var confirmDelete = false
    @State private var scene3DFailed = false
    @State private var spin3D = true
    @State private var refilling: BottleValue?
    @State private var blending: BottleValue?

    var body: some View {
        if let expr = bar.data.expressionByID[exprID] {
            content(expr)
        } else {
            ContentUnavailableView("Not in the catalog", systemImage: "wineglass").screen()
        }
    }

    private func content(_ expr: ExpressionInfo) -> some View {
        let brand = bar.data.brand(of: expr)
        let entry = bar.shelf.entries.first { $0.expr.id == exprID }
        let bottles = bar.data.bottles.filter { $0.expressionID == exprID }
        let live = bottles.filter { $0.status != .empty }.sorted { a, b in
            a.status != b.status ? a.status == .open : (a.createdAt ?? .distantPast) < (b.createdAt ?? .distantPast)
        }
        let current = live.first { $0.id == selected } ?? entry?.front ?? live.first
        let pours = bar.data.pours.filter { bar.data.expressionID(of: $0) == exprID }
        // a store pick or an unlisted batch: its own batch, proof and age
        let shown = Batches.withBottle(expr, current)
        return List {
            if NativeBottleView.isAvailable {
                Section {
                    // The web app's hero: the bottle, with the fill gauge stood
                    // up beside it; dragging it moves the whiskey as you go.
                    NativeBottleView(exprID: exprID, bottle: shownBottle(current))
                        .frame(height: 380)
                        .overlay(alignment: .trailing) {
                            if let b = current, b.status == .open {
                                VStack(spacing: 6) {
                                    Text("\(Int((fill * 100).rounded()))%")
                                        .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.amber)
                                    FillGauge(value: $fill) { bar.updateBottle(b.id) { $0.fill = fill } }
                                }
                                .padding(.vertical, 20)
                                .padding(.trailing, 14)
                            }
                        }
                        .listRowInsets(EdgeInsets())
                }
                .listRowBackground(Color.clear)
            } else if BarScene.isAvailable && !scene3DFailed && spin3D {
                Section {
                    BarSceneView(data: bar.data, mode: .detail(exprID: exprID, bottleID: current?.id)) { event in
                        if case .failed = event { scene3DFailed = true }
                    }
                    .frame(height: 360)
                    .listRowInsets(EdgeInsets())
                }
                .listRowBackground(Color.clear)
            }
            Section {
                header(expr, brand, current, show2D: !NativeBottleView.isAvailable && (!spin3D || scene3DFailed))
                stats(expr, current, backups: max(0, live.filter { $0.status == .sealed }.count - (current?.status == .sealed ? 1 : 0)))
            }
            .listRowBackground(Color.clear)

            if let b = current {
                Section {
                    bottleControls(b, liveCount: live.count)
                } header: {
                    Text(live.count > 1 ? "This bottle (\(live.firstIndex(of: b).map { $0 + 1 } ?? 1) of \(live.count))" : "Your bottle")
                }
                .listRowBackground(Theme.card)
            }

            if live.count > 1 {
                Section("All bottles") {
                    ForEach(live) { b in
                        Button { selected = b.id; fill = b.fill } label: {
                            HStack {
                                BottleThumb(expr: expr, brand: brand, bottle: b, height: 40)
                                VStack(alignment: .leading) {
                                    Text(b.status == .open ? "Open, \(Int((b.fill * 100).rounded()))%" : "Sealed").foregroundStyle(Theme.cream)
                                    Text(bottleSubtitle(b)).font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                if b.id == current?.id { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
                                if b.isDefault { Chip(text: "Pour from", color: Theme.moss) }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }

            Section {
                Button { pouring = true } label: { Label("Log a pour", systemImage: "wineglass") }
                    .disabled(live.isEmpty)
                Button {
                    var b = BottleValue(expressionID: exprID)
                    b.sizeML = current?.sizeML ?? 750
                    b.purchasedAt = Date()
                    bar.save(b)
                } label: { Label(live.isEmpty ? "Add a bottle of this" : "Add a backup to the bunker", systemImage: "plus.square.on.square") }
            }
            .listRowBackground(Theme.card)

            Section("Flavor") {
                FlavorRadar(values: expr.flavorValues)
                    .frame(height: 220)
                    .padding(.vertical, 8)
                if expr.flavorSource != "you" {
                    Text("Starting estimate. Edit the bottle to set your own.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .listRowBackground(Theme.card)

            Section("Tasting notes") {
                note("Nose", expr.myNose ?? expr.nose)
                note("Palate", expr.myPalate ?? expr.palate)
                note("Finish", expr.myFinish ?? expr.finishNotes)
                if let take = expr.myTake, !take.isEmpty { note("Your take", take) }
                if let b = expr.buyAgain, let label = Flavor.buyAgain.first(where: { $0.key == b })?.label {
                    Text(label).foregroundStyle(Theme.amber)
                }
                if let blurb = expr.blurb, !blurb.isEmpty { Text(blurb).font(.footnote).foregroundStyle(Theme.muted) }
            }
            .listRowBackground(Theme.card)

            Section("Details") {
                fact("Style", expr.kind.label)
                fact("Proof", Flavor.proofLabel(shown.proof))
                fact("Age", Flavor.ageLabel(shown.age))
                if let v = expr.mashBill { fact("Mash bill", v) }
                if let v = expr.distillery { fact("Distillery", v) }
                if let v = expr.finish { fact("Finish", v) }
                if let v = shown.batch, !v.isEmpty {
                    let n = Batches.name(v)
                    n.hasPrefix("Cask ") ? fact("Cask", v) : fact("Batch", n)
                }
                if let v = expr.msrp { fact("MSRP", v.formatted(.currency(code: "USD"))) }
                if let tags = expr.tags, !tags.isEmpty { fact("Tags", tags.map(Flavor.tagLabel).joined(separator: ", ")) }
            }
            .listRowBackground(Theme.card)

            if let entry { CocktailsForBottle(entry: entry) }

            if !pours.isEmpty {
                Section("Your pours") {
                    ForEach(pours.prefix(20)) { p in PourRow(pour: p, showName: false) }
                }
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .screen()
        .navigationTitle(expr.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Edit whiskey") { editingExpr = true }
                if let b = current { Button("Edit this bottle") { editingBottle = b } }
                if let b = current { Button("Delete this bottle", role: .destructive) { selected = b.id; confirmDelete = true } }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .onAppear { fill = current?.fill ?? 1 }
        .onChange(of: current?.fill) { _, v in fill = v ?? 1 }
        .sheet(isPresented: $pouring) {
            if let b = current { PourSheet(bottle: b, expr: expr) }
        }
        .sheet(isPresented: $editingExpr) { ExpressionEditor(expr: expr) }
        .sheet(item: $refilling) { b in RefillSheet(target: b) }
        .sheet(item: $blending) { b in RefillSheet(target: b, blend: true) }
        .sheet(item: $editingBottle) { b in BottleEditor(bottle: b) { movedTo = $0 } }
        .confirmationDialog("Moved on", isPresented: $exiting, titleVisibility: .visible) {
            ForEach(Flavor.exits, id: \.key) { x in
                Button(x.label) {
                    if let id = current?.id {
                        bar.updateBottle(id) { $0.status = .empty; $0.exit = x.key; $0.killedAt = Date() }
                    }
                }
            }
        } message: {
            Text("The bottle leaves the shelf without being finished.")
        }
        .confirmationDialog("Delete this bottle?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let id = current?.id { bar.deleteBottle(id) } }
        } message: {
            Text("It's removed from all your devices. To keep it in your history, mark it finished instead.")
        }
    }

    private func header(_ expr: ExpressionInfo, _ brand: BrandInfo?, _ b: BottleValue?, show2D: Bool) -> some View {
        var look = BottleLook(expr: expr, brand: brand, bottle: b)
        if b?.status == .open { look.fill = fill }
        return HStack(alignment: .bottom, spacing: 18) {
            if show2D {
                BottleArt(look: look, height: 200)
                    .overlay(alignment: .bottomTrailing) {
                        if BarScene.isAvailable && !scene3DFailed {
                            Button { spin3D = true } label: {
                                Label("3D", systemImage: "rotate.3d").font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.amber)
                            .foregroundStyle(Theme.onAmber)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(brand?.name ?? "")
                Text(expr.name).font(.display(.title2)).foregroundStyle(Theme.cream)
                Text("\(expr.kind.label) · \(Flavor.proofLabel(expr.proof)) proof · \(Flavor.ageLabel(expr.age))")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if let r = bar.shelf.entries.first(where: { $0.expr.id == exprID })?.stats?.rating {
                    Text("★ \(r.formatted()) / 10").font(.headline).foregroundStyle(Theme.amber)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func openControls(_ b: BottleValue, liveCount: Int) -> some View {
        Button { bar.updateBottle(b.id) { $0.status = .empty; $0.fill = 0; $0.killedAt = Date() } } label: {
            Label("Finished it 💀", systemImage: "checkmark.circle")
        }
        if liveCount > 1 {
            Toggle("Pour from this one", isOn: Binding(get: { b.isDefault }, set: { v in bar.updateBottle(b.id) { $0.isDefault = v } }))
        }
    }

    /// The bottle as drawn: an open one at the gauge's level while you drag.
    private func shownBottle(_ b: BottleValue?) -> BottleValue? {
        guard var b, b.status == .open else { return b }
        b.fill = fill
        return b
    }

    /// Proof, age, what's left and your rating, big, as the web app's bottle page has them.
    private func stats(_ expr: ExpressionInfo, _ b: BottleValue?, backups: Int) -> some View {
        let rating = bar.shelf.entries.first(where: { $0.expr.id == exprID })?.stats?.rating
        let left: String = b.map { $0.status == .sealed ? "Full" : "\(Int((($0.status == .open ? fill : $0.fill) * 100).rounded()))%" } ?? "—"
        return HStack(spacing: 8) {
            BigStat(label: "Proof", value: Flavor.proofLabel(expr.proof), sub: "")
            BigStat(label: "Age", value: expr.age.map { "\(Int($0))" } ?? "NAS", sub: expr.age != nil ? "years" : "")
            BigStat(label: "Left", value: left, sub: backups > 0 ? "+\(backups) sealed" : "")
            BigStat(label: "Rating", value: rating.map { $0.formatted() } ?? "—", sub: rating == nil ? "unrated" : "")
        }
        .padding(.bottom, 6)
    }

    @ViewBuilder private func bottleControls(_ b: BottleValue, liveCount: Int) -> some View {
        switch b.status {
        case .sealed:
            Button { bar.updateBottle(b.id) { $0.status = .open; $0.openedAt = Date() } } label: {
                Label("Crack it open", systemImage: "seal")
            }
        case .open where !NativeBottleView.isAvailable:
            VStack(alignment: .leading) {
                HStack {
                    Text("How full?")
                    Spacer()
                    Text("\(Int((fill * 100).rounded()))%").monospacedDigit().foregroundStyle(Theme.amber)
                }
                Slider(value: $fill, in: 0...1, step: 0.01, onEditingChanged: { editing in
                    if !editing { bar.updateBottle(b.id) { $0.fill = fill } }
                })
                .accessibilityLabel("Fill level")
                .sensoryFeedback(.selection, trigger: Int(fill * 10))
            }
            openControls(b, liveCount: liveCount)
        case .open:
            openControls(b, liveCount: liveCount)
        case .empty:
            EmptyView()
        }
        if b.status != .empty {
            if bar.data.bottles.contains(where: { $0.id != b.id && $0.expressionID == b.expressionID && $0.status != .empty }) {
                Button { refilling = b } label: { Label("Refill from another bottle", systemImage: "arrow.triangle.2.circlepath") }
            }
            if bar.data.expressionByID[b.expressionID]?.tags?.contains("infinity") == true {
                Button { blending = b } label: { Label("Pour into it", systemImage: "drop") }
            }
            Text("About \(PourMath.ozLabel(PourMath.ozLeft(b))) left").font(.caption).foregroundStyle(Theme.muted)
        }
        Button { exiting = true } label: { Label("Gifted, traded or sold", systemImage: "gift") }
        Text(bottleSubtitle(b)).font(.caption).foregroundStyle(Theme.muted)
    }

    private func bottleSubtitle(_ b: BottleValue) -> String {
        var parts = [Flavor.sizeLabel(b.sizeML)]
        if let d = b.openedAt, b.status == .open { parts.append("opened \(d.formatted(date: .abbreviated, time: .omitted))") }
        if let d = b.purchasedAt { parts.append("bought \(d.formatted(date: .abbreviated, time: .omitted))") }
        if let p = b.price { parts.append(p.formatted(.currency(code: "USD"))) }
        if !b.store.isEmpty { parts.append(b.store) }
        if !b.batch.isEmpty { parts.append(Batches.name(b.batch)) }
        if !b.pick.isEmpty { parts.append("pick: \(b.pick)" + (b.barrel.isEmpty ? "" : " · barrel \(b.barrel)")) }
        if let p = b.proof { parts.append("\(Flavor.proofLabel(p)) proof") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func note(_ label: String, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.amber)
                Text(text).foregroundStyle(Theme.cream)
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).foregroundStyle(Theme.cream).multilineTextAlignment(.trailing)
        }
    }
}

struct FlavorRadar: View {
    var values: [Double]

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let r = size / 2 - 22
            let n = Flavor.axes.count
            let point = { (i: Int, v: Double) -> CGPoint in
                let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
                return CGPoint(x: c.x + CGFloat(cos(a) * v / 5) * r, y: c.y + CGFloat(sin(a) * v / 5) * r)
            }
            ZStack {
                ForEach(1...5, id: \.self) { ring in
                    Path { p in
                        for i in 0..<n {
                            let pt = point(i, Double(ring))
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        p.closeSubpath()
                    }
                    .stroke(Theme.line, lineWidth: 0.5)
                }
                Path { p in
                    for i in 0..<n {
                        let pt = point(i, i < values.count ? values[i] : 0)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    p.closeSubpath()
                }
                .fill(Theme.amber.opacity(0.35))
                .overlay(
                    Path { p in
                        for i in 0..<n {
                            let pt = point(i, i < values.count ? values[i] : 0)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        p.closeSubpath()
                    }
                    .stroke(Theme.amber, lineWidth: 1.5)
                )
                ForEach(0..<n, id: \.self) { i in
                    Text(Flavor.axes[i].label)
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                        .position(point(i, 6.1))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Flavor.axes.indices.map { "\(Flavor.axes[$0].label) \(Int(values[safe: $0] ?? 0))" }.joined(separator: ", "))
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

private struct BigStat: View {
    var label: String
    var value: String
    var sub: String

    var body: some View {
        VStack(spacing: 2) {
            Text(label.uppercased()).font(.caption2.weight(.medium)).tracking(1.2).foregroundStyle(Theme.muted)
            Text(value).font(.display(.title2)).foregroundStyle(Theme.cream).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(sub.isEmpty ? " " : sub).font(.caption2).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// The web app's FillGauge: its slider stood on end beside the bottle. Drag
/// anywhere on it; ticks at quarters, a click each tenth, saved on release.
struct FillGauge: View {
    @Binding var value: Double
    var onCommit: () -> Void

    var body: some View {
        GeometryReader { geo in
            let h = max(1, geo.size.height - 32)
            ZStack(alignment: .top) {
                Capsule().fill(Color.black.opacity(0.3))
                    .overlay(Capsule().stroke(Color.white.opacity(0.08)))
                Capsule().fill(Color.white.opacity(0.1))
                    .frame(width: 8, height: h)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(LinearGradient(colors: [Theme.amber.opacity(0.6), Theme.amber], startPoint: .bottom, endPoint: .top))
                            .frame(height: h * value)
                    }
                    .offset(y: 16)
                ForEach([0.25, 0.5, 0.75], id: \.self) { t in
                    Rectangle().fill(Color.white.opacity(0.12)).frame(width: 28, height: 1).offset(y: 16 + h * (1 - t))
                }
                Circle().fill(Theme.night).overlay(Circle().stroke(Theme.amber, lineWidth: 2))
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
                    .offset(y: 16 + h * (1 - value) - 12)
            }
            .frame(width: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let v = Double(1 - (g.location.y - 16) / h)
                        value = (max(0, min(1, v)) * 100).rounded() / 100
                    }
                    .onEnded { _ in onCommit() }
            )
        }
        .frame(width: 44)
        .sensoryFeedback(.selection, trigger: Int(value * 10))
        .accessibilityElement()
        .accessibilityLabel("How full")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { d in
            value = max(0, min(1, value + (d == .increment ? 0.05 : -0.05)))
            onCommit()
        }
    }
}
