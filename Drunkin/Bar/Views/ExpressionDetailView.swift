import SwiftUI

struct ExpressionDetailView: View {
    let exprID: String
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
        return List {
            if NativeBottleView.isAvailable {
                Section {
                    NativeBottleView(exprID: exprID, bottle: current)
                        .frame(height: 380)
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
                                BottleArt(look: BottleLook(expr: expr, brand: brand, bottle: b), height: 40, showLabel: false)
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
                fact("Proof", Flavor.proofLabel(expr.proof))
                fact("Age", Flavor.ageLabel(expr.age))
                if let v = expr.mashBill { fact("Mash bill", v) }
                if let v = expr.distillery { fact("Distillery", v) }
                if let v = expr.finish { fact("Finish", v) }
                if let v = expr.batch { fact("Batch", v) }
                if let v = expr.msrp { fact("MSRP", v.formatted(.currency(code: "USD"))) }
                if let tags = expr.tags, !tags.isEmpty { fact("Tags", tags.map(Flavor.tagLabel).joined(separator: ", ")) }
            }
            .listRowBackground(Theme.card)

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
        .sheet(item: $editingBottle) { b in BottleEditor(bottle: b) }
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

    @ViewBuilder private func bottleControls(_ b: BottleValue, liveCount: Int) -> some View {
        switch b.status {
        case .sealed:
            Button { bar.updateBottle(b.id) { $0.status = .open; $0.openedAt = Date() } } label: {
                Label("Crack it open", systemImage: "seal")
            }
        case .open:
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
            Button { bar.updateBottle(b.id) { $0.status = .empty; $0.fill = 0; $0.killedAt = Date() } } label: {
                Label("Finished it 💀", systemImage: "checkmark.circle")
            }
            if liveCount > 1 {
                Toggle("Pour from this one", isOn: Binding(get: { b.isDefault }, set: { v in bar.updateBottle(b.id) { $0.isDefault = v } }))
            }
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
        if !b.pick.isEmpty { parts.append("pick: \(b.pick)") }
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
