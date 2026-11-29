import CoreData
import SwiftUI
import UniformTypeIdentifiers

private let bottleEntity = ShelfModel.model.entitiesByName["ShelfBottle"]!
private let wishEntity = ShelfModel.model.entitiesByName["WishItem"]!

struct ShelfTab: View {
    enum Section: String, CaseIterable, Identifiable {
        case shelf = "Shelf", wishlist = "Wishlist", pick = "Pick"
        var id: String { rawValue }
    }

    @State private var section: Section = .shelf
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                switch section {
                case .shelf: ShelfListView()
                case .wishlist: WishlistView()
                case .pick: PickView()
                }
            }
            .screen()
            .navigationTitle("Home bar")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { BottleDetailView(id: $0) }
        }
        .environment(\.managedObjectContext, ShelfStore.shared.context)
    }
}

// MARK: Shelf list

struct ShelfListView: View {
    @FetchRequest(entity: bottleEntity, sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)])
    private var bottles: FetchedResults<ShelfBottle>

    @State private var search = ""
    @State private var typeFilter: SpiritType?
    @State private var adding = false
    @State private var showFinished = false
    @State private var importing = false
    @State private var message: String?

    private var facts: [BottleFacts] { bottles.map(\.facts) }

    private var lines: [ShelfLine] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return Shelf.lines(facts).filter { line in
            (typeFilter == nil || line.front.type == typeFilter)
                && (q.isEmpty || line.front.name.lowercased().contains(q) || line.front.distillery.lowercased().contains(q))
        }
    }

    private var finished: [BottleFacts] {
        facts.filter { $0.status == .finished }.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    var body: some View {
        let summary = Shelf.summary(facts)
        List {
            if facts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your home bar").font(.display(.title3)).foregroundStyle(Theme.cream)
                    Text("Add the bottles on your shelf to keep track of what's open, how full each one is, and what's waiting in the back. Your shelf syncs to your other devices through your own iCloud.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    Button { adding = true } label: { Label("Add a bottle", systemImage: "plus") }
                        .buttonStyle(.primary)
                        .padding(.top, 4)
                }
                .padding(.vertical, 8)
                .listRowBackground(Theme.card)
            } else {
                SwiftUI.Section {
                    HStack {
                        stat(summary.open, "open")
                        stat(summary.sealed, "sealed")
                        stat(summary.low, "running low")
                    }
                    .listRowBackground(Theme.card)
                }

                SwiftUI.Section {
                    ForEach(lines) { line in
                        NavigationLink(value: line.front.id) { ShelfRow(line: line) }
                            .listRowBackground(Theme.card)
                    }
                } header: {
                    Text(typeFilter?.label ?? "On the shelf")
                }

                if !finished.isEmpty {
                    SwiftUI.Section {
                        if showFinished {
                            ForEach(finished) { b in
                                NavigationLink(value: b.id) { ShelfRow(line: ShelfLine(front: b, backups: [])) }
                                    .listRowBackground(Theme.card)
                            }
                        }
                    } header: {
                        Button(showFinished ? "Hide finished (\(finished.count))" : "Show finished (\(finished.count))") {
                            withAnimation { showFinished.toggle() }
                        }
                        .font(.footnote)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $search, prompt: "Name or distillery")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("All types") { typeFilter = nil }
                    ForEach(SpiritType.allCases) { t in Button(t.label) { typeFilter = t } }
                } label: {
                    Image(systemName: typeFilter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("Filter by type")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if let data = try? ShelfStore.shared.exportData() {
                        ShareLink(item: ShelfExport(data: data), preview: SharePreview("Drunkin Shelf")) {
                            Label("Export shelf", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button { importing = true } label: { Label("Import shelf", systemImage: "square.and.arrow.down") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Shelf file")
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add a bottle")
            }
        }
        .sheet(isPresented: $adding) {
            BottleEditorView(bottle: BottleFacts(type: typeFilter ?? .bourbon)) { _ = ShelfStore.shared.save($0) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let n = try ShelfStore.shared.importData(data)
                message = "Imported \(n) bottle\(n == 1 ? "" : "s")."
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? "Couldn't read that file."
            }
        }
        .alert("Shelf import", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func stat(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.numeral(.title2)).foregroundStyle(Theme.gold)
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct ShelfRow: View {
    var line: ShelfLine

    var body: some View {
        let b = line.front
        HStack(spacing: 14) {
            BottleArt(bottle: b, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(b.displayName).font(.headline).foregroundStyle(Theme.cream).lineLimit(2)
                Text(subtitle(b)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                HStack(spacing: 6) {
                    tag(b.status == .open ? "\(Int((b.fill * 100).rounded()))% full" : b.status.label,
                        color: b.isLow ? Theme.alert : (b.status == .sealed ? Theme.gold : Theme.water))
                    if !line.backups.isEmpty { tag("+\(line.backups.count) backup\(line.backups.count == 1 ? "" : "s")", color: Theme.moss) }
                    if let r = b.rating { tag(String(repeating: "★", count: r), color: Theme.amber) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func subtitle(_ b: BottleFacts) -> String {
        var parts = [b.type.label]
        if !b.distillery.isEmpty { parts.append(b.distillery) }
        if let p = b.proof { parts.append("\(p.formatted()) proof") }
        return parts.joined(separator: " · ")
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}

// MARK: Bottle detail

struct BottleDetailView: View {
    let id: UUID
    @FetchRequest private var matches: FetchedResults<ShelfBottle>
    @Environment(\.dismiss) private var dismiss
    @State private var fill: Double = 1
    @State private var editing = false
    @State private var confirmDelete = false

    init(id: UUID) {
        self.id = id
        _matches = FetchRequest(entity: bottleEntity, sortDescriptors: [],
                                predicate: NSPredicate(format: "uuid == %@", id as CVarArg))
    }

    private var store: ShelfStore { .shared }

    var body: some View {
        if let obj = matches.first {
            content(obj.facts, obj)
        } else {
            ContentUnavailableView("Bottle not found", systemImage: "wineglass")
                .screen()
        }
    }

    private func content(_ b: BottleFacts, _ obj: ShelfBottle) -> some View {
        Form {
            SwiftUI.Section {
                HStack(spacing: 18) {
                    BottleArt(bottle: BottleFacts(type: b.type, fill: b.status == .open ? fill : b.fill, status: b.status, liquidHex: b.liquidHex), height: 120)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.displayName).font(.display(.title2)).foregroundStyle(Theme.cream)
                        if !b.distillery.isEmpty { Text(b.distillery).foregroundStyle(Theme.muted) }
                        Text(details(b)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.vertical, 6)
            }

            SwiftUI.Section {
                switch b.status {
                case .sealed:
                    Button { store.update(id) { ShelfRules.setStatus(.open, on: $0) } } label: {
                        Label("Open this bottle", systemImage: "seal")
                    }
                case .open:
                    VStack(alignment: .leading) {
                        HStack {
                            Text("How full?")
                            Spacer()
                            Text("\(Int((fill * 100).rounded()))%").monospacedDigit().foregroundStyle(Theme.gold)
                        }
                        Slider(value: $fill, in: 0...1, step: ShelfRules.fillStep, onEditingChanged: { editing in
                            if !editing { store.update(id) { ShelfRules.setFill(fill, on: $0) } }
                        })
                        .accessibilityLabel("Fill level")
                    }
                    Button { store.update(id) { ShelfRules.setStatus(.finished, on: $0) } } label: {
                        Label("Mark as finished", systemImage: "checkmark.circle")
                    }
                case .finished:
                    Button { store.update(id) { ShelfRules.setStatus(.open, on: $0) } } label: {
                        Label("Back on the shelf", systemImage: "arrow.uturn.backward")
                    }
                }
                Button { store.addBackup(of: id) } label: {
                    Label("Add a sealed backup", systemImage: "plus.square.on.square")
                }
            } header: {
                Text(b.status.label)
            } footer: {
                if b.status == .open { Text("Fill level is a rough guess by eye. Drag it whenever the bottle looks different.") }
            }

            SwiftUI.Section("Your rating") {
                HStack {
                    ForEach(1...5, id: \.self) { n in
                        Button {
                            store.update(id) { var c = $0; c.rating = c.rating == n ? nil : n; return c }
                        } label: {
                            Image(systemName: (b.rating ?? 0) >= n ? "star.fill" : "star")
                                .font(.title2)
                                .foregroundStyle(Theme.amber)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(n) star\(n == 1 ? "" : "s")")
                    }
                }
            }

            if !b.notes.isEmpty {
                SwiftUI.Section("Notes") { Text(b.notes) }
            }

            SwiftUI.Section {
                Button("Delete bottle", role: .destructive) { confirmDelete = true }
            }
        }
        .screen()
        .navigationTitle(b.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { editing = true }
        }
        .onAppear { fill = b.fill }
        .onChange(of: b.fill) { _, new in fill = new }
        .sheet(isPresented: $editing) {
            BottleEditorView(bottle: b) { _ = store.save($0) }
        }
        .confirmationDialog("Delete this bottle?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(obj)
                dismiss()
            }
        } message: {
            Text("It's removed from all your devices. To keep it in your history, mark it finished instead.")
        }
    }

    private func details(_ b: BottleFacts) -> String {
        var parts = [b.type.label]
        if let p = b.proof { parts.append("\(p.formatted()) proof") }
        if let a = b.ageYears { parts.append("\(a.formatted()) yr") }
        parts.append("\(b.sizeML) ml")
        if let p = b.price { parts.append(p.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Editor

struct BottleEditorView: View {
    @State var bottle: BottleFacts
    var onSave: (BottleFacts) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var proofText = ""
    @State private var ageText = ""
    @State private var priceText = ""

    private static let sizes = [50, 200, 375, 700, 750, 1000, 1750]

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section("Bottle") {
                    TextField("Name", text: $bottle.name)
                        .textInputAutocapitalization(.words)
                    TextField("Distillery or brand", text: $bottle.distillery)
                        .textInputAutocapitalization(.words)
                    Picker("Type", selection: $bottle.type) {
                        ForEach(SpiritType.allCases) { Text($0.label).tag($0) }
                    }
                }
                SwiftUI.Section("Details") {
                    TextField("Proof", text: $proofText).keyboardType(.decimalPad)
                    TextField("Age in years", text: $ageText).keyboardType(.decimalPad)
                    Picker("Size", selection: $bottle.sizeML) {
                        ForEach(Self.sizes, id: \.self) { Text("\($0) ml").tag($0) }
                    }
                    TextField("Price paid", text: $priceText).keyboardType(.decimalPad)
                    TextField("Where you got it", text: $bottle.store)
                }
                SwiftUI.Section("Notes") {
                    TextField("Tasting notes, pick, barrel…", text: $bottle.notes, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .screen()
            .navigationTitle(bottle.name.isEmpty ? "New bottle" : bottle.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var b = bottle
                        b.proof = Self.number(proofText)
                        b.ageYears = Self.number(ageText)
                        b.price = Self.number(priceText)
                        if b.createdAt == nil { b.createdAt = Date() }
                        onSave(b)
                        dismiss()
                    }
                    .disabled(bottle.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                proofText = bottle.proof.map { $0.formatted() } ?? ""
                ageText = bottle.ageYears.map { $0.formatted() } ?? ""
                priceText = bottle.price.map { $0.formatted() } ?? ""
                if !Self.sizes.contains(bottle.sizeML) { bottle.sizeML = 750 }
            }
        }
    }

    static func number(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.number(from: t)?.doubleValue ?? Double(t.replacingOccurrences(of: ",", with: "."))
    }
}

// MARK: Wishlist

struct WishlistView: View {
    @FetchRequest(entity: wishEntity, sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)])
    private var wishes: FetchedResults<WishItem>
    @State private var adding = false
    @State private var draft = WishFacts()

    var body: some View {
        List {
            if wishes.isEmpty {
                Text("Bottles you're hunting for. Unicorns, wants and maybes. When you find one, tap Found it and it moves to your shelf.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .listRowBackground(Theme.card)
            }
            ForEach(WishPriority.allCases) { priority in
                let items = wishes.filter { $0.facts.priority == priority }
                if !items.isEmpty {
                    SwiftUI.Section(priority.label) {
                        ForEach(items, id: \.objectID) { item in
                            let w = item.facts
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.displayName).font(.headline).foregroundStyle(Theme.cream)
                                    Text([w.type.label, w.distillery].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Button("Found it") { _ = ShelfStore.shared.found(item) }
                                    .buttonStyle(.bordered)
                                    .tint(Theme.moss)
                            }
                            .listRowBackground(Theme.card)
                            .swipeActions {
                                Button("Delete", role: .destructive) { ShelfStore.shared.delete(item) }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .toolbar {
            Button { draft = WishFacts(); adding = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add to wishlist")
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                Form {
                    TextField("Name", text: $draft.name).textInputAutocapitalization(.words)
                    TextField("Distillery or brand", text: $draft.distillery).textInputAutocapitalization(.words)
                    Picker("Type", selection: $draft.type) {
                        ForEach(SpiritType.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("How bad do you want it?", selection: $draft.priority) {
                        ForEach(WishPriority.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                }
                .screen()
                .navigationTitle("Wishlist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { adding = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            draft.createdAt = Date()
                            ShelfStore.shared.save(draft)
                            adding = false
                        }
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: Picker

struct PickView: View {
    @FetchRequest(entity: bottleEntity, sortDescriptors: [])
    private var bottles: FetchedResults<ShelfBottle>
    @State private var options = PickOptions()
    @State private var picks: [Pick]?

    var body: some View {
        Form {
            SwiftUI.Section {
                Picker("In the mood for", selection: $options.mood) {
                    ForEach(PickMood.allCases) { Text($0.label).tag($0) }
                }
                Picker("Type", selection: $options.type) {
                    Text("Anything").tag(SpiritType?.none)
                    ForEach(SpiritType.allCases) { Text($0.label).tag(SpiritType?.some($0)) }
                }
                Picker("Proof", selection: $options.proof) {
                    ForEach(ProofBand.allCases) { Text($0.label).tag($0) }
                }
                Button {
                    picks = BottlePicker.pick(from: bottles.map(\.facts), options: options, seed: UInt64.random(in: 0...UInt64.max))
                } label: {
                    Label("What should I open?", systemImage: "sparkles")
                }
                .buttonStyle(.primary)
                .listRowBackground(Color.clear)
            }

            if let picks {
                SwiftUI.Section("Try one of these") {
                    if picks.isEmpty {
                        Text("Nothing on your shelf matches. Loosen the filters or add a bottle.")
                            .foregroundStyle(Theme.muted)
                    }
                    ForEach(picks) { p in
                        NavigationLink(value: p.bottle.id) {
                            HStack(spacing: 14) {
                                BottleArt(bottle: p.bottle, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.bottle.displayName).font(.headline).foregroundStyle(Theme.cream)
                                    Text(p.reason).font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .onChange(of: options) { _, _ in picks = nil }
    }
}
