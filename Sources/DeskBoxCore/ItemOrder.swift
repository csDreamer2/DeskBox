import Foundation

extension Box {
    /// Keep names for legacy layouts and volumes without persistent file identifiers.
    public mutating func rememberOrder(_ items: [URL]) {
        order = items.map(\.lastPathComponent)
        var keys: [String: String] = [:]
        for url in items { keys[url.lastPathComponent] = Self.identity(url) }
        orderKeys = keys
    }

    public func sortedItems(_ items: [URL]) -> [URL] {
        let byName = items.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        guard !order.isEmpty else { return byName }
        var available = Dictionary(byName.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        var slots = [URL?](repeating: nil, count: order.count)
        if let orderKeys {
            // Reserve identities before falling back to paths. A new file may reuse a renamed file's name.
            var matches: [String: [String]] = [:]
            for item in byName {
                if let key = Self.identity(item) { matches[key, default: []].append(item.lastPathComponent) }
            }
            for (index, name) in order.enumerated() {
                guard let key = orderKeys[name], let names = matches[key] else { continue }
                let matched = names.contains(name) ? name : (names.count == 1 ? names.first : nil)
                if let matched { slots[index] = available.removeValue(forKey: matched) }
            }
        }
        for (index, name) in order.enumerated() where slots[index] == nil {
            slots[index] = available.removeValue(forKey: name)
        }
        return slots.compactMap { $0 } + byName.filter { available[$0.lastPathComponent] != nil }
    }

    private static func identity(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileIdentifierKey, .volumeUUIDStringKey]),
            let volume = values.volumeUUIDString, let file = values.fileIdentifier
        else { return nil }
        return "\(volume)/\(file)"
    }
}
