import SwiftUI

/// Your tasting log: log a drink from here, then every night you've logged.
struct LogTab: View {
    @Environment(BarStore.self) private var bar
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var search = ""
    @State private var filter: PourLog.Filter?
    @State private var picking = false
    @State private var pourFor: ShelfEntry?
    @State private var editing: PourValue?
    @State private var log = Memo<LogKey, LogPage>()
    @State private var around = Memo<LogKey, LogExtras>()

    private struct LogKey: Equatable {
        var revision: Int
        var search = ""
        var filter: PourLog.Filter?
        var recipes = 0
        var tonight: Date?
    }

    private struct LogPage {
        var empty: Bool
        var nights: [PourLog.Night]
    }

    private struct LogExtras {
        var calendar: [PourLog.Cell]
        var lately: [ShelfEntry]
        var filters: [(filter: PourLog.Filter, label: String)]
    }

    private func page() -> LogPage {
        log(LogKey(revision: bar.data.revision, search: search, filter: filter, recipes: bar.customCocktails.count)) {
            let rows = PourLog.rows(bar.data, query: search, filter: filter, custom: bar.customCocktails)
            return LogPage(empty: rows.isEmpty, nights: PourLog.nights(rows))
        }
    }

    private func extras() -> LogExtras {
        around(LogKey(revision: bar.data.revision, tonight: PourLog.night(Date()))) {
            LogExtras(calendar: PourLog.calendar(bar.data, weeks: NightCalendar.weeks),
                      lately: PourLog.lately(bar.data, shelf: bar.shelf, limit: 10),
                      filters: PourLog.filters(bar.data))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                list(proxy)
            }
            .screen()
            .searchable(text: $search, prompt: "Bottle, person, place or note")
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { picking = true } label: { Image(systemName: "plus") }.accessibilityLabel("Log a drink")
                }
            }
            .sheet(isPresented: $picking) { LogDrinkSheet { path.append(BarRoute.cocktails) } }
            .sheet(item: $pourFor) { e in PourSheet(bottle: e.front, expr: e.expr) }
            .sheet(item: $editing) { p in
                PourSheet(expr: expression(of: p), existing: p) { path.append(BarRoute.expression($0)) }
            }
            .barDestinations()
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let page = page(), extras = extras()
        let nights = page.nights
        return List {
            if !searching { logSection(extras.lately) }
            if bar.data.pours.isEmpty {
                EmptyNote(icon: "wineglass", title: "Nothing logged yet",
                          text: "Rate what you pour and keep notes, and every night shows up here.")
            } else {
                Section {
                    filterChips(extras.filters)
                    if !searching && filter == nil {
                        NightCalendar(cells: extras.calendar) { day in
                            guard let first = nights.first(where: { $0.day == day })?.pours.first else { return }
                            withAnimation { proxy.scrollTo(first.id, anchor: .center) }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if page.empty {
                    Section { Text("Nothing in your log matches.").foregroundStyle(Theme.muted) }
                        .listRowBackground(Theme.card)
                }
            }
            ForEach(nights) { n in
                Section(PourLog.title(n.day)) {
                    ForEach(n.pours) { row($0) }
                }
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }

    private func row(_ p: PourValue) -> some View {
        Button { editing = p } label: { PourRow(pour: p) }
            .contextMenu {
                Button { editing = p } label: { Label("Edit", systemImage: "pencil") }
                if !bar.bottlesToLogAgain(p).isEmpty {
                    Button { model.logAgain(p, in: bar) } label: { Label("Log again", systemImage: "arrow.counterclockwise") }
                }
                Button(role: .destructive) { model.deletePour(p, in: bar) } label: { Label("Delete", systemImage: "trash") }
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", role: .destructive) { model.deletePour(p, in: bar) }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if !bar.bottlesToLogAgain(p).isEmpty {
                    Button("Log again") { model.logAgain(p, in: bar) }.tint(Theme.amber)
                }
            }
    }

    /// The way in: a button, and the bottles you reach for one tap from their pour.
    private func logSection(_ lately: [ShelfEntry]) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Button { picking = true } label: { Label("Log a drink", systemImage: "wineglass") }
                    .buttonStyle(.primary)
                    // The section rounds its corners more than the button does.
                    .clipShape(Capsule())
                if !lately.isEmpty {
                    Text("Or one you poured lately").font(.caption).foregroundStyle(Theme.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(lately) { e in
                                Button { pourFor = e } label: { RecentBottle(entry: e, name: bar.data.fullName(e.expr)) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Log \(bar.data.fullName(e.expr))")
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    private func filterChips(_ filters: [(filter: PourLog.Filter, label: String)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.filter) { f in
                    PersonChip(name: f.label, on: filter == f.filter) { filter = filter == f.filter ? nil : f.filter }
                }
            }
        }
        .scrollClipDisabled()
        .listRowInsets(EdgeInsets())
    }

    /// The pour's whiskey, or a stand-in when it has left the catalog, so the pour can still be edited or deleted.
    private func expression(of p: PourValue) -> ExpressionInfo {
        bar.data.expression(bar.data.expressionID(of: p)) ?? ExpressionInfo(id: p.expressionID ?? "", brand: "", name: "Deleted whiskey")
    }
}

private struct RecentBottle: View {
    var entry: ShelfEntry
    var name: String

    var body: some View {
        VStack(spacing: 6) {
            BottleThumb(expr: entry.expr, brand: entry.brand, bottle: entry.front, height: 84)
                .frame(height: 84)
            Text(name)
                .font(.caption2)
                .foregroundStyle(Theme.cream)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
        }
        .padding(8)
        .frame(width: 92)
        .card()
        .contentShape(Rectangle())
    }
}

/// The web app's 20-week grid, a square a night, columns are weeks. Here the
/// color is the night's best rating rather than how much was poured.
/// Tapping near a logged night goes to it.
struct NightCalendar: View {
    static let weeks = 20
    var cells: [PourLog.Cell]
    var onPick: (Date) -> Void
    private let gap: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let step = (geo.size.width + gap) / CGFloat(Self.weeks)
                Canvas { ctx, _ in
                    for (i, c) in cells.enumerated() where !c.future {
                        let r = CGRect(x: CGFloat(i / 7) * step, y: CGFloat(i % 7) * step, width: step - gap, height: step - gap)
                        if c.logged && c.best == nil {
                            // Logged but not rated: an outline, so it doesn't read as a low score.
                            ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 2.5), with: .color(Theme.brass.opacity(0.7)), lineWidth: 1.5)
                        } else {
                            ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Self.color(c)))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { t in
                    if let day = nearest(t.location, step: step) { onPick(day) }
                })
            }
            .aspectRatio(CGFloat(Self.weeks) / 7, contentMode: .fit)
            HStack(spacing: 4) {
                Text("Last \(Self.weeks) weeks. Tap a night to see it.")
                Spacer()
                Text("Rated low")
                ForEach([4.0, 6, 8, 9], id: \.self) { r in
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(PourLog.Cell(day: .distantPast, logged: true, best: r))).frame(width: 9, height: 9)
                }
                Text("high")
            }
            .font(.caption2)
            .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nights you logged in the last \(Self.weeks) weeks, by their best rating. Each night is listed below.")
    }

    /// The squares are smaller than a fingertip: the closest logged night within about one square.
    private func nearest(_ p: CGPoint, step: CGFloat) -> Date? {
        cells.enumerated()
            .filter { $0.element.logged }
            .map { i, c in
                (day: c.day, d: hypot((CGFloat(i / 7) + 0.5) * step - p.x, (CGFloat(i % 7) + 0.5) * step - p.y))
            }
            .filter { $0.d < step * 1.6 }
            .min { $0.d < $1.d }?.day
    }

    private static func color(_ c: PourLog.Cell) -> Color {
        guard c.logged, let b = c.best else { return Theme.cream.opacity(0.06) }
        return Theme.amber.opacity(b < 5 ? 0.35 : b < 7 ? 0.55 : b < 9 ? 0.8 : 1)
    }
}
