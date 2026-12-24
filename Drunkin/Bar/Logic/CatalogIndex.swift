import Foundation

/// The catalog ready to search: each whiskey's full name and search text are
/// worked out once, in name order, instead of on every letter typed.
struct CatalogIndex {
    struct Row: Identifiable {
        var expr: ExpressionInfo
        var brand: BrandInfo?
        var name: String
        /// A line's batches; empty for a whiskey that isn't released in batches.
        var batches: [ExpressionInfo]
        /// Style, batches and proof, as the add screen says it.
        var detail: String
        fileprivate var text: String
        fileprivate var ownText: String
        var id: String { expr.id }
    }

    /// Every whiskey, by name.
    private(set) var all: [Row] = []
    /// The ones you'd pick from a list: a whiskey released in batches is one row (its base).
    private(set) var listed: [Row] = []

    init(_ data: BarData) {
        let lines = Dictionary(grouping: data.expressions.filter { $0.line != nil && $0.line != $0.id }, by: { $0.line ?? "" })
        let rows = data.expressions.map { e -> Row in
            let name = data.fullName(e)
            let batches = Batches.isListed(e) ? lines[e.id] ?? [] : []
            let own = "\(name) \(e.batch ?? "") \(Batches.code(e.batch))"
            let inside = batches.map { "\($0.name) \($0.batch ?? "") \(Batches.code($0.batch))" }.joined(separator: " ")
            let detail = batches.isEmpty
                ? "\(e.kind.label) · \(Flavor.proofLabel(e.proof)) proof"
                : "\(e.kind.label) · \(batches.count) \(Batches.arePicks(e) ? "picks" : "batches") · \(Batches.proofRange(batches)) proof"
            return Row(expr: e, brand: data.brand(of: e), name: name, batches: batches, detail: detail,
                       text: Self.fold("\(own) \(e.distillery ?? "") \(inside)"), ownText: Self.fold(own))
        }
        all = rows.sorted {
            let c = $0.name.localizedCaseInsensitiveCompare($1.name)
            return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
        }
        listed = all.filter { Batches.isListed($0.expr) }
    }

    /// Lower case, no accents, plain apostrophes: "makers" and "maker’s" both find Maker's Mark.
    static func fold(_ s: String) -> String {
        var out = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        out.unicodeScalars.removeAll { $0 == "’" || $0 == "'" || $0 == "`" }
        return out
    }

    static func words(_ q: String) -> [String] { fold(q).split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Rows to add a bottle of; names that start with what was typed come first.
    func toAdd(_ query: String) -> [Row] {
        let words = Self.words(query)
        guard let first = words.first else { return listed }
        let hits = listed.filter { r in words.allSatisfy { r.text.contains($0) } }
        return hits.filter { $0.ownText.hasPrefix(first) } + hits.filter { !$0.ownText.hasPrefix(first) }
    }

    /// Any whiskey, batches too; one released in batches comes before its batches.
    func search(_ query: String, limit: Int) -> [ExpressionInfo] {
        let words = Self.words(query)
        guard !words.isEmpty else { return [] }
        let hits = all.filter { r in words.allSatisfy { r.ownText.contains($0) } }
        return Array((hits.filter { Batches.isListed($0.expr) } + hits.filter { !Batches.isListed($0.expr) }).prefix(limit).map(\.expr))
    }
}
