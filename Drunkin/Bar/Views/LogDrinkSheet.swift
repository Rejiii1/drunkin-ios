import SwiftUI

/// "What did you have?": a bottle on your shelf (the ones you poured lately
/// first) or any whiskey you had out, then the pour itself, in one sheet.
struct LogDrinkSheet: View {
    var onCocktails: () -> Void
    @Environment(BarStore.self) private var bar
    @Environment(\.dismiss) private var dismiss
    @State private var place: Place = .shelf
    @State private var search = ""
    @State private var chosen: Choice?
    @State private var creating = false

    enum Place: Hashable { case shelf, out }

    private struct Choice: Hashable {
        var expr: ExpressionInfo
        var bottle: BottleValue?
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Where you had it", selection: $place) {
                        Text("My shelf").tag(Place.shelf)
                        Text("Somewhere else").tag(Place.out)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if place == .shelf { shelfSections } else { outSections }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .screen()
            .contentMargins(.top, 12, for: .scrollContent)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: place == .shelf ? "Search your shelf" : "Search every whiskey")
            .autocorrectionDisabled()
            .navigationTitle("What did you have?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(item: $chosen) { c in
                PourForm(bottle: c.bottle, expr: c.expr, close: { dismiss() })
            }
            .sheet(isPresented: $creating) {
                ExpressionEditor(expr: ExpressionInfo(id: "", brand: "", name: query)) { e in
                    DispatchQueue.main.async { chosen = Choice(expr: e) }
                }
            }
            .onAppear { if bar.shelf.entries.isEmpty { place = .out } }
        }
    }

    // MARK: My shelf

    @ViewBuilder private var shelfSections: some View {
        if query.isEmpty {
            let lately = PourLog.lately(bar.data, shelf: bar.shelf, limit: 5)
            let shown = Set(lately.map(\.id))
            let rest = bar.shelf.entries.filter { !shown.contains($0.id) }
            if !bar.shelf.entries.isEmpty {
                Section {
                    Button { dismiss(); onCocktails() } label: {
                        Label("Make a cocktail", systemImage: "wineglass").foregroundStyle(Theme.cream)
                    }
                }
                .listRowBackground(Theme.card)
            }
            shelfSection("Poured lately", lately)
            shelfSection("Open", rest.filter { $0.front.status == .open })
            shelfSection("Sealed", rest.filter { $0.front.status == .sealed })
        } else {
            let hits = bar.shelf.entries.filter { Derive.matches($0, query) }
            shelfSection("On your shelf", hits)
            Section {
                Button { place = .out } label: {
                    Label("Search every whiskey for “\(query)”", systemImage: "magnifyingglass").foregroundStyle(Theme.amber)
                }
            } footer: {
                if hits.isEmpty { Text("Nothing on your shelf matches.") }
            }
            .listRowBackground(Theme.card)
        }
        if bar.shelf.entries.isEmpty && query.isEmpty {
            Section { Text("Your shelf is empty. Add bottles on the Bar tab, or log something you had somewhere else.").foregroundStyle(Theme.muted) }
                .listRowBackground(Theme.card)
        }
    }

    @ViewBuilder private func shelfSection(_ title: String, _ entries: [ShelfEntry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { e in
                    row(e.expr, bottle: e.front, detail: e.front.status == .sealed ? "Sealed" : "\(Int((e.front.fill * 100).rounded()))% left")
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    // MARK: Somewhere else

    @ViewBuilder private var outSections: some View {
        if query.isEmpty {
            let had = PourLog.hadOut(bar.data)
            let hunted = PourLog.hunted(bar.data).filter { h in !had.contains { $0.id == h.id } }
            catalogSection("Had out before", had)
            catalogSection("On your hunt list", hunted)
            if had.isEmpty && hunted.isEmpty {
                Section { Text("At a bar, a friend's, a tasting: search for what you had.").foregroundStyle(Theme.muted) }
                    .listRowBackground(Theme.card)
            }
        } else {
            catalogSection("Matches", bar.catalogIndex.search(query, limit: 40))
            Section {
                Button { Keyboard.hide(); creating = true } label: {
                    Label("Not listed? Add “\(query)”", systemImage: "plus.circle").foregroundStyle(Theme.amber)
                }
            }
            .listRowBackground(Theme.card)
        }
    }

    @ViewBuilder private func catalogSection(_ title: String, _ list: [ExpressionInfo]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(list) { e in row(e, bottle: nil, detail: "\(e.kind.label) · \(Flavor.proofLabel(e.proof)) proof") }
            }
            .listRowBackground(Theme.card)
        }
    }

    private func row(_ e: ExpressionInfo, bottle: BottleValue?, detail: String) -> some View {
        Button { Keyboard.hide(); chosen = Choice(expr: e, bottle: bottle) } label: {
            HStack(spacing: 12) {
                BottleThumb(expr: e, brand: bar.data.brand(of: e), bottle: bottle, height: 48)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bar.data.fullName(e)).foregroundStyle(Theme.cream).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(Theme.muted).monospacedDigit()
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted.opacity(0.6)).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
}
