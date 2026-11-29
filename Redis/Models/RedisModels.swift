import Foundation

enum KeyValueType: String, CaseIterable, Sendable {
    case string, hash, list, set, zset, stream, unknown

    var icon: String {
        switch self {
        case .string: return "textformat"
        case .hash: return "tablecells"
        case .list: return "list.bullet"
        case .set: return "circle.grid.cross"
        case .zset: return "chart.bar"
        case .stream: return "waveform.path.ecg"
        case .unknown: return "questionmark.circle"
        }
    }
    var tint: String {
        switch self {
        case .string: return "blue"
        case .hash: return "purple"
        case .list: return "green"
        case .set: return "orange"
        case .zset: return "pink"
        case .stream: return "teal"
        case .unknown: return "gray"
        }
    }
}

struct RedisKeyInfo: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let ttl: Int
    let size: Int64?

    var id: String { name }
    var valueType: KeyValueType {
        switch type.lowercased() {
        case "string": return .string
        case "hash": return .hash
        case "list": return .list
        case "set": return .set
        case "zset": return .zset
        case "stream": return .stream
        default: return .unknown
        }
    }
    var ttlText: String {
        if ttl == -1 { return "永久" }
        if ttl == -2 { return "已过期" }
        if ttl < 60 { return "\(ttl)s" }
        if ttl < 3600 { return "\(ttl/60)m" }
        if ttl < 86400 { return "\(ttl/3600)h" }
        return "\(ttl/86400)d"
    }
}

enum KeySortMode: String, CaseIterable, Sendable {
    case nameAsc, nameDesc, type, ttl

    var label: String {
        switch self {
        case .nameAsc: return "名称 ↑"
        case .nameDesc: return "名称 ↓"
        case .type: return "类型"
        case .ttl: return "过期时间"
        }
    }

    func sort(_ keys: [RedisKeyInfo]) -> [RedisKeyInfo] {
        switch self {
        case .nameAsc: return keys.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameDesc: return keys.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .type: return keys.sorted { ($0.type, $0.name) < ($1.type, $1.name) }
        case .ttl: return keys.sorted {
            let a = $0.ttl < 0 ? Int.max : $0.ttl
            let b = $1.ttl < 0 ? Int.max : $1.ttl
            return a < b
        }
        }
    }
}

struct ConnectionConfig: Codable, Sendable {
    var host: String = "127.0.0.1"
    var port: UInt16 = 6379
    var needsPassword: Bool = false
    var password: String = ""
    var name: String = ""
}

struct KeyEditDraft {
    var key: String = ""
    var type: KeyValueType = .string
    var value: String = ""
    var ttl: Int = -1
}
