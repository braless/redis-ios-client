import Foundation

/// A folder node in the colon-delimited key tree.
struct KeyFolder: Identifiable, Hashable, Sendable {
    let id: String          // full path id
    let name: String        // display name
    let keys: [RedisKeyInfo]     // keys stored directly in this folder
    let children: [KeyFolder]    // subfolders

    var totalCount: Int { keys.count + children.reduce(0) { $0 + $1.totalCount } }
}

/// A row in the key browser: either a folder or a direct key.
enum KeyTreeNode: Identifiable, Hashable, Sendable {
    case folder(KeyFolder)
    case key(RedisKeyInfo)

    var id: String {
        switch self {
        case .folder(let f): return "folder:" + f.id
        case .key(let k): return "key:" + k.name
        }
    }
}

enum KeyTreeBuilder {
    /// Build a colon-delimited hierarchy. Keys without ':' remain as direct rows at the root.
    /// A prefix key that both is a value and has descendants is shown inside its group.
    static func build(from keys: [RedisKeyInfo], sort: KeySortMode) -> [KeyTreeNode] {
        let sorted = sort.sort(keys)
        var folders: [String: MutableFolder] = [:]
        var rootKeys: [RedisKeyInfo] = []

        // Pass 1: keys with ':' — build the folder hierarchy.
        for key in sorted where key.name.contains(":") {
            let parts = key.name.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let rootID = parts[0]
            let root = folders[rootID] ?? MutableFolder(id: rootID, name: rootID)
            folders[rootID] = root

            var cursor = root
            for i in 1..<parts.count {
                let id = parts[0...i].joined(separator: ":")
                let child = cursor.children[id] ?? MutableFolder(id: id, name: parts[i])
                cursor.children[id] = child
                cursor = child
            }
            cursor.keys.append(key)
        }

        // Pass 2: plain keys — put into same-named folder if one exists, otherwise a direct row.
        for key in sorted where !key.name.contains(":") {
            if let folder = folders[key.name] {
                folder.keys.append(key)
            } else {
                rootKeys.append(key)
            }
        }

        var nodes: [KeyTreeNode] = folders.values
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { .folder($0.freeze()) }
        nodes.append(contentsOf: rootKeys.map { .key($0) })
        return nodes
    }

    private final class MutableFolder {
        let id: String
        let name: String
        var children: [String: MutableFolder] = [:]
        var keys: [RedisKeyInfo] = []

        init(id: String, name: String) { self.id = id; self.name = name }

        func freeze() -> KeyFolder {
            KeyFolder(
                id: id,
                name: name,
                keys: keys,
                children: children.values
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    .map { $0.freeze() }
            )
        }
    }
}
