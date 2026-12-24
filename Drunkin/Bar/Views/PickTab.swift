import SwiftUI

struct PickTab: View {
    @Binding var path: NavigationPath
    @Environment(BarStore.self) private var bar
    @State private var moods: Set<String> = []
    @State private var includeSealed = false
    @State private var spun: PickItem?
    @State private var theme = "surprise"
    @State private var count = 4
    @State private var blind = false
    @State private var allFlights = false
    @State private var spins = 0
    @State private var itemMemo = Memo<ItemKey, [PickItem]>()

    private struct ItemKey: Equatable { var revision: Int; var sealed: Bool }

    var body: some View {
        NavigationStack(path: $path) {
            let items = itemMemo(ItemKey(revision: bar.data.revision, sealed: includeSealed)) {
                BarPicker.items(bar.data, shelf: bar.shelf, includeSealed: includeSealed)
            }
            let ranked = moods.isEmpty ? [] : BarPicker.rank(items, moods: Array(moods), options: .init(fresh: true))
            List {
                Section {
                    Button {
                        spins += 1
                        withAnimation(.spring) {
                            spun = BarPicker.random(items, options: .init(fresh: true, moods: Array(moods)), seed: UInt64.random(in: 1...UInt64(UInt32.max)))
                        }
                    } label: { Label("Spin for a random pour", systemImage: "dice") }
                        .disabled(items.isEmpty)
                        .sensoryFeedback(.impact, trigger: spins)
                    if let s = spun, let e = bar.data.expressionByID[s.exprID] {
                        NavigationLink(value: BarRoute.expression(s.exprID)) {
                            HStack(spacing: 12) {
                                BottleThumb(expr: e, brand: bar.data.brand(of: e), bottle: bar.data.bottleByID[s.id], height: 70)
                                VStack(alignment: .leading) {
                                    Text(s.brand).font(.caption).foregroundStyle(Theme.muted)
                                    Text(e.name).font(.headline).foregroundStyle(Theme.cream)
                                    Text("\(Flavor.proofLabel(s.proof)) proof").font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                    Toggle("Include sealed bottles", isOn: $includeSealed)
                } header: { Text("What should I pour?") }
                .listRowBackground(Theme.card)

                CocktailPickSection()

                Section("In the mood for") {
                    MoodChips(items: Flavor.moods.map { ($0.key, "\($0.emoji) \($0.label)") }, selected: $moods)
                    ForEach(ranked.prefix(5)) { s in
                        NavigationLink(value: BarRoute.expression(s.item.exprID)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.item.name).foregroundStyle(Theme.cream)
                                Text(s.why.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)

                Section {
                    let found = BarPicker.availableThemes(items)
                    let themes = found.isEmpty ? [BarPicker.themes[0]] : found
                    // A theme your shelf can no longer fill falls back to one it can.
                    let theme = themes.contains { $0.key == self.theme } ? self.theme : themes[0].key
                    Picker("Theme", selection: Binding(get: { theme }, set: { self.theme = $0 })) {
                        ForEach(themes) { Text($0.label).tag($0.key) }
                    }
                    Stepper("Pours: \(count)", value: $count, in: 3...5)
                    Toggle("Blind (letters, not names)", isOn: $blind)
                    Button {
                        let picks = BarPicker.buildFlight(items, theme: theme, count: count, seed: UInt64.random(in: 1...UInt64(UInt32.max)))
                        guard !picks.isEmpty else { return }
                        let label = BarPicker.themes.first { $0.key == theme }?.label ?? "Flight"
                        let id = bar.save(FlightValue(name: label, theme: theme, blind: blind, items: picks.map(\.id)))
                        path.append(BarRoute.flight(id))
                    } label: { Label("Build a flight", systemImage: "square.stack.3d.up") }
                        .disabled(items.count < 3)
                } header: { Text("Flights") } footer: {
                    Text("A spread with contrast, poured low to high proof. Rate each glass, then reveal.")
                }
                .listRowBackground(Theme.card)

                if !bar.data.flights.isEmpty {
                    Section("Past flights") {
                        ForEach(allFlights ? bar.data.flights : Array(bar.data.flights.prefix(5))) { f in
                            NavigationLink(value: BarRoute.flight(f.id)) {
                                HStack {
                                    Text(f.name).foregroundStyle(Theme.cream)
                                    Spacer()
                                    Text(f.createdAt?.formatted(date: .abbreviated, time: .omitted) ?? "").font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        if !allFlights && bar.data.flights.count > 5 {
                            Button("Show all \(bar.data.flights.count)") { withAnimation { allFlights = true } }
                        }
                    }
                    .listRowBackground(Theme.card)
                }

                Section {
                    NavigationLink(value: Route.tastingsHome) {
                        Label("Tasting night with friends", systemImage: "person.3")
                    }
                } footer: {
                    Text("Everyone scores on their own phone, nearby, no internet needed. Scores stay hidden until you reveal.")
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .screen()
            .navigationTitle("Pick")
            .navigationBarTitleDisplayMode(.inline)
            .barDestinations()
            .navigationDestination(for: Route.self) { $0.destination(path: $path) }
        }
    }
}

/// Mood chips that wrap onto new lines.
struct MoodChips: View {
    var items: [(String, String)]
    @Binding var selected: Set<String>

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(items, id: \.0) { key, label in
                let on = selected.contains(key)
                PersonChip(name: label, on: on) {
                    if on { selected.remove(key) } else { selected.insert(key) }
                }
            }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// A flight: pour order, letters when blind, a rating and notes per glass, reveal.
struct FlightDetailView: View {
    let flightID: String
    @Environment(BarStore.self) private var bar
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let f = bar.data.flights.first(where: { $0.id == flightID }) {
            List {
                Section {
                    Text(BarPicker.themes.first { $0.key == f.theme }?.blurb ?? "").foregroundStyle(Theme.muted)
                    if f.blind && !f.revealed {
                        Text("Blind: have someone else pour each glass by its letter.").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .listRowBackground(Theme.card)
                ForEach(Array(f.items.enumerated()), id: \.element) { i, bottleID in
                    glass(f, index: i, bottleID: bottleID)
                        .listRowBackground(Theme.card)
                }
                Section {
                    if f.blind {
                        Button(f.revealed ? "Hide names again" : "Reveal") {
                            var g = f; g.revealed.toggle(); bar.save(g)
                        }
                    }
                    Button("Delete flight", role: .destructive) { confirmDelete = true }
                }
                .listRowBackground(Theme.card)
            }
            .listStyle(.insetGrouped)
            .screen()
            .navigationTitle(f.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete this flight?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { bar.deleteFlight(f.id); dismiss() }
            }
        } else {
            ContentUnavailableView("Flight not found", systemImage: "square.stack.3d.up").screen()
        }
    }

    private func glass(_ f: FlightValue, index i: Int, bottleID: String) -> some View {
        let b = bar.data.bottleByID[bottleID]
        let e = bar.data.expression(b?.expressionID)
        let hidden = f.blind && !f.revealed
        return Section {
            HStack(spacing: 12) {
                Text(BarPicker.letter(i)).font(.numeral(.title)).foregroundStyle(Theme.amber).frame(width: 32)
                VStack(alignment: .leading) {
                    Text(hidden ? "Glass \(BarPicker.letter(i))" : bar.data.fullName(e)).font(.headline).foregroundStyle(Theme.cream)
                    if !hidden, let e { Text("\(Flavor.proofLabel(e.proof)) proof · \(Flavor.ageLabel(e.age))").font(.caption).foregroundStyle(Theme.muted) }
                }
            }
            GlassNote(flightID: f.id, bottleID: bottleID, saved: f.notes[bottleID] ?? FlightNote())
        }
    }
}

/// One glass's rating and notes. Held here while you slide and type, and saved
/// as you pause or leave, so the whole bar isn't saved and rebuilt per tick.
private struct GlassNote: View {
    var flightID: String
    var bottleID: String
    var saved: FlightNote
    @Environment(BarStore.self) private var bar
    @State private var note: FlightNote
    @FocusState private var typing: Bool

    init(flightID: String, bottleID: String, saved: FlightNote) {
        self.flightID = flightID
        self.bottleID = bottleID
        self.saved = saved
        _note = State(initialValue: saved)
    }

    var body: some View {
        VStack(spacing: 10) {
            RatingField(rating: $note.rating)
            Divider().overlay(Theme.line)
            TextField("Notes", text: $note.notes, axis: .vertical).focused($typing)
        }
        .task(id: note) {
            guard note != saved else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onChange(of: typing) { _, now in if !now { save() } }
        // From another of your devices.
        .onChange(of: saved) { was, now in if note == was { note = now } }
        .onDisappear { save() }
    }

    private func save() {
        guard var f = bar.data.flights.first(where: { $0.id == flightID }), (f.notes[bottleID] ?? FlightNote()) != note else { return }
        f.notes[bottleID] = note
        bar.save(f)
    }
}
