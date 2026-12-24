import Foundation

/// Runs jobs off the main thread a few at a time. Opening the bar means
/// hundreds of meshes and pictures; starting them all at once fills memory
/// with half-made ones and can leave no thread free to finish any.
enum Parallel {
    static let width = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))

    static func map<Job, Out>(_ jobs: [Job], width: Int = Parallel.width, _ work: @escaping @Sendable (Job) async -> Out?) async -> [Out] {
        await withTaskGroup(of: Out?.self) { group in
            var next = jobs.makeIterator()
            for _ in 0..<max(1, width) {
                guard let j = next.next() else { break }
                group.addTask { await work(j) }
            }
            var out: [Out] = []
            while let done = await group.next() {
                if let done { out.append(done) }
                if let j = next.next() { group.addTask { await work(j) } }
            }
            return out
        }
    }
}
