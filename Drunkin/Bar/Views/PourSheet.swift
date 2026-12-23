import SwiftUI

/// Log a pour, or edit one: PourForm in a sheet of its own.
struct PourSheet: View {
    var bottle: BottleValue?
    let expr: ExpressionInfo
    var existing: PourValue?
    var onOpenBottle: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PourForm(bottle: bottle, expr: expr, existing: existing, onOpenBottle: onOpenBottle, close: { dismiss() })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
        }
    }
}

/// What a pour was: size, rating, how it was served, what you tasted. With no
/// bottle it was had somewhere else, and nothing comes off the shelf.
struct PourForm: View {
    let expr: ExpressionInfo
    var existing: PourValue?
    var onOpenBottle: ((String) -> Void)?
    var close: () -> Void
    private let startBottle: BottleValue?

    @Environment(BarStore.self) private var bar
    @Environment(AppModel.self) private var model
    @State private var bottleID: String?
    @State private var pour = PourValue()
    @State private var loaded = false
    /// The bottle as it was when the pour was logged, so the sheet holds still while it closes.
    @State private var poured: BottleValue?
    @State private var mixing: Recipe?
    @State private var askKill = false
    @State private var confirmDelete = false

    init(bottle: BottleValue?, expr: ExpressionInfo, existing: PourValue? = nil, onOpenBottle: ((String) -> Void)? = nil, close: @escaping () -> Void) {
        startBottle = bottle.flatMap { $0.status == .empty ? nil : $0 }
        self.expr = expr
        self.existing = existing
        self.onOpenBottle = onOpenBottle
        self.close = close
    }

    /// The bottle a new pour comes out of.
    private var bottle: BottleValue? {
        if let poured { return poured }
        guard existing == nil, let startBottle else { return nil }
        return bar.data.bottleByID[bottleID ?? startBottle.id] ?? startBottle
    }

    /// A logged drink made from a recipe: its name is the recipe's, not free text.
    private var knownRecipe: Recipe? { existing.flatMap { bar.recipe($0.cocktail) } }
    private var mixed: [PourValue] { existing.map { bar.mixParts(of: $0.id) } ?? [] }

    var body: some View {
        Form {
            if let bottle {
                Section {
                    PourStage(bottle: bottle, expr: expr, oz: pour.oz, style: pour.style)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Group {
                nameSection
                if pour.away { placeSection }
                sizeSection
                Section("Rating") { RatingField(rating: $pour.rating) }
                Section("What you tasted") {
                    TagChips(tags: $pour.tags)
                    TextField("Notes", text: $pour.notes, axis: .vertical).lineLimit(2...8)
                }
                Section {
                    if !pour.away { WhoPicker(personID: $pour.personID) }
                    DatePicker("When", selection: $pour.pouredAt, in: ...Date())
                } header: {
                    Text(pour.away ? "When" : "Who it's for")
                } footer: {
                    if pour.personID != nil { Text("Their pour stays in your log but doesn't count toward your ratings.") }
                }
                if existing != nil { actionsSection }
            }
            .listRowBackground(Theme.card)
        }
        .screen()
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(existing != nil ? "Edit pour" : pour.away ? "Had it somewhere else" : "Log a pour")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if existing != nil {
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: saveEdit) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if existing == nil {
                Button(logTitle, action: log)
                    .buttonStyle(.primary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Theme.night)
            }
        }
        .sheet(item: $mixing) { r in
            if let entry {
                MixSheet(recipe: r, parts: Cocktails.parts(r, base: entry, n: 1, picks: [:], entries: bar.shelf.entries), servings: 1, onDone: close)
            }
        }
        .alert("That was the last of it. Kill the bottle?", isPresented: $askKill) {
            Button("Kill it") {
                if let id = bottle?.id { bar.updateBottle(id) { $0.status = .empty; $0.fill = 0; $0.killedAt = Date() } }
                close()
            }
            Button("Not yet", role: .cancel) { close() }
        } message: {
            Text("Moves it to Dead Soldiers.")
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let existing {
            pour = existing
        } else {
            pour.expressionID = expr.id
            pour.away = startBottle == nil
            pour.oz = pour.away ? 1 : PourLog.usualOz(bar.data, expr.id) ?? bar.defaultPourOz
        }
    }

    // MARK: Sections

    private var nameSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(bar.data.fullName(expr)).font(.headline).foregroundStyle(Theme.cream)
                Text("\(expr.kind.label) · \(Flavor.proofLabel(expr.proof)) proof").font(.caption).foregroundStyle(Theme.muted)
            }
            if let bottle, let startBottle {
                let options = PourLog.bottles(bar.data, of: startBottle.expressionID, first: startBottle)
                if options.count > 1 {
                    Picker("From", selection: Binding(get: { bottle.id }, set: { bottleID = $0 })) {
                        ForEach(options) { Text(PourLog.bottleLabel($0)).tag($0.id) }
                    }
                }
            }
        }
    }

    private var placeSection: some View {
        Section {
            TextField("Bar, friend, store tasting", text: $pour.place)
            WrapLayout(spacing: 8) {
                ForEach(PourLog.places(bar.data), id: \.self) { p in
                    PersonChip(name: p, on: pour.place == p) { pour.place = pour.place == p ? "" : p }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Where")
        } footer: {
            if existing == nil { Text("It goes in your log and counts toward the whiskey's rating. Nothing comes out of a bottle.") }
        }
    }

    private var sizeSection: some View {
        Section("The pour") {
            SizePicker(oz: $pour.oz)
            if mixed.isEmpty {
                Picker("Served", selection: $pour.style) {
                    ForEach(Flavor.styles, id: \.key) { Text($0.label).tag($0.key) }
                }
            }
            if pour.style == "cocktail" {
                if existing == nil, let entry {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Make it from a recipe: every bottle in it comes down.").font(.caption).foregroundStyle(Theme.muted)
                        RecipeQuickPick(entry: entry) { mixing = $0 }
                    }
                }
                if let r = knownRecipe {
                    LabeledContent("Drink", value: r.name)
                } else {
                    TextField(existing == nil && entry != nil ? "Or just name it" : "Which cocktail", text: $pour.cocktail)
                }
            }
        }
    }

    private var actionsSection: some View {
        Section {
            if let existing, !bar.bottlesToLogAgain(existing).isEmpty {
                Button { model.logAgain(existing, in: bar); close() } label: { Label("Log it again", systemImage: "arrow.counterclockwise") }
            }
            if let onOpenBottle, bar.data.expressionByID[expr.id] != nil {
                Button { close(); onOpenBottle(expr.id) } label: { Label("Open its page", systemImage: "wineglass") }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash").foregroundStyle(Theme.alert) }
                .confirmationDialog("Delete this from your log?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        if let existing { model.deletePour(existing, in: bar) }
                        close()
                    }
                } message: {
                    if !pour.away {
                        Text(mixed.isEmpty ? "The whiskey goes back in the bottle." : "The whole drink comes off the log, and every bottle in it gets its pour back.")
                    }
                }
        }
    }

    /// This bottle as a shelf entry, poured from itself.
    private var entry: ShelfEntry? {
        guard let bottle, var e = bar.shelf.entries.first(where: { $0.expr.id == bottle.expressionID }) else { return nil }
        e.front = bottle
        return e
    }

    // MARK: Saving

    private var logTitle: String {
        guard let bottle else { return "Log it" }
        let size = PourMath.ozLabel(pour.oz)
        return bottle.status == .sealed ? "Crack it open and log \(size)" : "Log \(size)"
    }

    private var cleaned: PourValue {
        var p = pour
        if p.style != "cocktail" { p.cocktail = "" }
        if !p.away { p.place = "" }
        return p
    }

    private func saveEdit() {
        bar.updatePour(cleaned)
        close()
    }

    private func log() {
        var p = cleaned
        let before = bottle
        p.bottleID = before?.id
        poured = before
        let id = bar.logPour(p)
        model.logged("Logged \(PourMath.ozLabel(p.oz)) of \(bar.data.fullName(expr))", id: id, before: before.map { [$0] } ?? [], in: bar)
        if let b = before, let now = bar.data.bottleByID[b.id], now.fill <= 0.01 {
            // The bottle's fate is the question now; Undo would only talk over it.
            model.toast = nil
            askKill = true
        } else {
            close()
        }
    }
}

extension AppModel {
    /// Says what was logged, with Undo.
    func logged(_ text: String, id: String, before: [BottleValue], in bar: BarStore) {
        withAnimation { toast = Toast(text: text, undo: { bar.undoLog(id, before: before) }) }
    }

    func logAgain(_ p: PourValue, in bar: BarStore) {
        let drink = Cocktails.name(of: p.cocktail, custom: bar.customCocktails)
        let name = p.style == "cocktail" && !drink.isEmpty ? drink : "\(PourMath.ozLabel(p.oz)) of \(bar.data.fullName(bar.data.expression(bar.data.expressionID(of: p))))"
        guard let out = bar.logAgain(p) else { return }
        logged("Logged \(name)", id: out.id, before: out.before, in: bar)
    }

    func deletePour(_ p: PourValue, in bar: BarStore) {
        // As stored, not as the form was left: the edit was never saved.
        let rows = bar.data.pours.filter { $0.id == p.id } + bar.mixParts(of: p.id)
        bar.deletePour(p.id)
        withAnimation { toast = Toast(text: "Deleted from your log", undo: { bar.restorePours(rows) }) }
    }
}

// MARK: Fields

/// The web app's size picker: the common pours as big segments, quarter ounces under them.
struct SizePicker: View {
    @Binding var oz: Double

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(PourMath.sizes, id: \.self) { s in
                    let on = oz == s
                    Button { oz = s } label: {
                        VStack(spacing: 2) {
                            Text(Self.label(s)).font(.display(.title3))
                            Text("OZ").font(.caption2.weight(.medium)).tracking(1.6).opacity(0.7)
                        }
                        .foregroundStyle(on ? Theme.onAmber : Theme.cream)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(on ? Theme.amber : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(PourMath.ozLabel(s))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Theme.night.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Stepper(value: $oz, in: 0.25...8, step: 0.25) {
                HStack {
                    Text("Size")
                    Spacer()
                    Text(PourMath.ozLabel(oz)).monospacedDigit().foregroundStyle(Theme.amber)
                }
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: oz)
    }

    private static func label(_ s: Double) -> String { s == 0.5 ? "½" : s == 1.5 ? "1½" : s.formatted() }
}

/// 1 to 10 in halves with the scale's word; unrated until you slide.
struct RatingField: View {
    @Binding var rating: Double?

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(rating.map { Flavor.ratingWord($0) } ?? "Slide to rate, 1 to 10")
                    .foregroundStyle(rating == nil ? Theme.muted : Theme.cream)
                if rating != nil {
                    Button("Clear") { rating = nil }.buttonStyle(.borderless).font(.caption).tint(Theme.muted)
                }
                Spacer()
                Text(rating.map { $0.formatted() } ?? "–").font(.display(.title2)).monospacedDigit()
                    .foregroundStyle(rating == nil ? Theme.muted : Theme.amber)
            }
            Slider(value: Binding(get: { rating ?? 5.5 }, set: { rating = $0 }), in: 1...10, step: 0.5)
                .tint(rating == nil ? Theme.line : Theme.amber)
                .accessibilityLabel("Rating")
                .accessibilityValue(rating.map { "\($0.formatted()), \(Flavor.ratingWord($0))" } ?? "Not rated")
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: rating)
    }
}

/// One-tap tasting notes. Ones from an import that aren't on the list show too.
struct TagChips: View {
    @Binding var tags: [String]

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(Flavor.tastingTags + tags.filter { !Flavor.tastingTags.contains($0) }, id: \.self) { t in
                let on = tags.contains(t)
                Button {
                    if on { tags.removeAll { $0 == t } } else { tags.append(t) }
                } label: {
                    Text(t)
                        .font(.subheadline)
                        .foregroundStyle(on ? Theme.amber : Theme.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(on ? Theme.amber.opacity(0.15) : .clear, in: Capsule())
                        .overlay(Capsule().stroke(on ? Theme.amber.opacity(0.6) : Theme.line))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: tags)
    }
}

// MARK: Row

/// One pour. In the log (`showName`) it has its bottle and the time, under the
/// night it belongs to; on a whiskey's own page, the date.
struct PourRow: View {
    var pour: PourValue
    var showName = true
    @Environment(BarStore.self) private var bar

    var body: some View {
        let expr = bar.data.expression(bar.data.expressionID(of: pour))
        HStack(alignment: .center, spacing: 12) {
            if showName {
                Group {
                    if let expr {
                        BottleThumb(expr: expr, brand: bar.data.brand(of: expr), bottle: nil, height: 56)
                    } else {
                        Image(systemName: "wineglass").foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 32)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                if showName {
                    Text(isDrink ? drinkName : expr == nil ? "Deleted whiskey" : bar.data.fullName(expr))
                        .font(.headline).foregroundStyle(Theme.cream).lineLimit(2)
                }
                if isDrink && pour.mixID == nil { Text(mixLine(expr)).font(.caption).foregroundStyle(Theme.amber.opacity(0.85)).lineLimit(2) }
                Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
                if !pour.tags.isEmpty { Text(pour.tags.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.brass).lineLimit(2) }
                if !pour.notes.isEmpty { Text(pour.notes).font(.footnote).foregroundStyle(Theme.cream.opacity(0.85)).lineLimit(showName ? 3 : nil) }
            }
            Spacer(minLength: 0)
            if let r = pour.rating {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(r.formatted()).font(.display(.title3)).monospacedDigit().foregroundStyle(pour.personID == nil ? Theme.amber : Theme.muted)
                    Text(Flavor.ratingWord(r)).font(.caption2).foregroundStyle(Theme.muted)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts = [pour.pouredAt.formatted(date: showName ? .omitted : .abbreviated, time: .shortened)]
        if let pid = pour.personID, let p = bar.data.people.first(where: { $0.id == pid }) { parts.append("for \(p.name)") }
        // A drink's sizes are on its own line, bottle by bottle.
        if isDrink {
            if !showName { parts.append(drinkName) }
        } else {
            if pour.oz > 0 { parts.append(PourMath.ozLabel(pour.oz)) }
            parts.append(Flavor.styles.first { $0.key == pour.style }?.label.lowercased() ?? pour.style)
        }
        if pour.away { parts.append(pour.place.isEmpty ? "somewhere else" : pour.place) }
        return parts.joined(separator: " · ")
    }

    private var isDrink: Bool { pour.style == "cocktail" && !pour.cocktail.isEmpty }
    private var drinkName: String { Cocktails.name(of: pour.cocktail, custom: bar.customCocktails) }

    /// What went in: this pour's bottle, then the rest of the drink.
    private func mixLine(_ expr: ExpressionInfo?) -> String {
        let rest = bar.mixParts(of: pour.id).compactMap { p in
            bar.data.expression(bar.data.expressionID(of: p)).map { "\(Cocktails.ozText(p.oz)) \(bar.data.fullName($0))" }
        }
        let first = "\(Cocktails.ozText(pour.oz)) \(bar.data.fullName(expr))"
        return ([first] + rest).joined(separator: " + ")
    }
}
