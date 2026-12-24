import Foundation

/// Keeps the last thing worked out for the same inputs. A view's body runs
/// again for every sheet, keystroke and selection; its lists only need working
/// out when what they're made from changes. Held in `@State`.
@MainActor
final class Memo<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ make: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let v = make()
        last = (key, v)
        return v
    }
}
