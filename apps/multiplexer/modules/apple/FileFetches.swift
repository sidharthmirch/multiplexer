import Foundation

/// The files on their way: one fetch for each, and every topic that asked for it hears when it is in.
@MainActor final class FileFetches {
    private var waiting: [String: Set<String>] = [:]
    /// Not tried again until `forgetFailures` or the next launch.
    private var failed: Set<String> = []

    func ask(_ name: String, topic: String, fetch: @escaping () async throws -> Void, arrived: @escaping @MainActor (Set<String>) -> Void) {
        guard !failed.contains(name) else { return }
        let first = waiting[name] == nil
        waiting[name, default: []].insert(topic)
        guard first else { return }
        Task { @MainActor in
            do {
                try await fetch()
                arrived(waiting.removeValue(forKey: name) ?? [])
            } catch {
                waiting.removeValue(forKey: name)
                failed.insert(name)
            }
        }
    }

    func forgetFailures() { failed.removeAll() }

    /// The changed topics to tell app.ts. A source that watches `info:<room>/members` or `rooms:pictures`
    /// watches `info:<room>` or `rooms` too and is asked once for each topic it hears, so the narrower one
    /// is left out when the wider one changed as well. A room id has its own `:`, so only `/` is split.
    nonisolated static func uncovered(_ topics: Set<String>) -> [String] {
        topics.filter { topic in
            if topic == "rooms:pictures" { return !topics.contains("rooms") }
            guard let slash = topic.lastIndex(of: "/") else { return true }
            return !topics.contains(String(topic[..<slash]))
        }
    }
}
