import Foundation
import SwiftUI

@MainActor
final class RedisStore: ObservableObject {
    @Published var isConnected = false
    @Published var connecting = false
    @Published var errorMessage: String?
    @Published var successMessage: String?
    @Published var databases: Int = 16
    @Published var currentDB: Int = 0
    @Published var keys: [RedisKeyInfo] = []
    @Published var sortMode: KeySortMode = .nameAsc
    @Published var searchText = ""
    @Published var isLoadingKeys = false
    @Published var selectedKey: RedisKeyInfo?
    @Published var savedConfig = ConnectionConfig()

    private let client = RedisClient()

    private enum Storage {
        static let config = "com.oaife.redis.config"
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Storage.config),
           let decoded = try? JSONDecoder().decode(ConnectionConfig.self, from: data) {
            savedConfig = decoded
        }
    }

    var groupedKeys: [KeyTreeNode] {
        let filtered: [RedisKeyInfo]
        if searchText.isEmpty {
            filtered = keys
        } else {
            filtered = keys.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        return KeyTreeBuilder.build(from: filtered, sort: sortMode)
    }

    var totalKeys: Int { keys.count }

    // MARK: - Connection
    func connect(config: ConnectionConfig) async {
        connecting = true
        errorMessage = nil
        defer { connecting = false }
        do {
            try await client.connect(config: RedisClient.Config(host: config.host, port: config.port, password: config.needsPassword ? config.password : nil))
            var saved = config
            saved.password = config.needsPassword ? config.password : ""
            savedConfig = saved
            if let data = try? JSONEncoder().encode(saved) {
                UserDefaults.standard.set(data, forKey: Storage.config)
            }
            isConnected = true
            currentDB = 0
            await loadDatabaseCount()
            await refreshKeys()
            flash("连接成功")
        } catch {
            isConnected = false
            errorMessage = error.localizedDescription
        }
    }

    /// Connect automatically at launch when a saved configuration exists.
    /// On failure the app stays on / returns to the login screen with the error shown.
    func autoConnectIfConfigured() async {
        guard !isConnected, !connecting else { return }
        let saved = savedConfig
        guard !saved.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await connect(config: saved)
    }

    func disconnect() {
        client.disconnect()
        isConnected = false
        keys = []
        selectedKey = nil
    }

    private func loadDatabaseCount() async {
        do {
            let value = try await client.command(["CONFIG", "GET", "databases"])
            if case .array(let arr) = value, arr.count >= 2, let s = arr[1].stringValue, let n = Int(s) {
                databases = n
            }
        } catch {
            // CONFIG may be disabled; keep default 16
        }
    }

    func selectDatabase(_ index: Int) async {
        guard isConnected else { return }
        do {
            _ = try await client.command(["SELECT", String(index)])
            currentDB = index
            selectedKey = nil
            await refreshKeys()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Keys
    func refreshKeys() async {
        guard isConnected else { return }
        isLoadingKeys = true
        defer { isLoadingKeys = false }
        do {
            var all: [String] = []
            var cursor = "0"
            var scanned = 0
            repeat {
                let res = try await client.command(["SCAN", cursor, "COUNT", "500"])
                guard case .array(let pair) = res, pair.count >= 2,
                      let next = pair[0].stringValue,
                      case .array(let items) = pair[1] else { break }
                cursor = next
                let names = items.compactMap { $0.stringValue }
                all.append(contentsOf: names)
                scanned += names.count
            } while cursor != "0" && scanned < 200_000

            var infos: [RedisKeyInfo] = []
            infos.reserveCapacity(all.count)
            for name in all {
                let type = (try? await client.command(["TYPE", name]))?.stringValue ?? "none"
                let ttl = Int((try? await client.command(["TTL", name]))?.intValue ?? -2)
                let size = (try? await client.command(["MEMORY", "USAGE", name]))?.intValue
                infos.append(RedisKeyInfo(name: name, type: type, ttl: ttl, size: size))
            }
            keys = infos
            if let sel = selectedKey, let updated = infos.first(where: { $0.name == sel.name }) {
                selectedKey = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - CRUD
    func createKey(_ draft: KeyEditDraft) async -> Bool {
        guard isConnected, !draft.key.isEmpty else { return false }
        do {
            switch draft.type {
            case .string:
                _ = try await client.command(["SET", draft.key, draft.value])
            case .hash:
                let pairs = Self.parsePairs(draft.value)
                guard !pairs.isEmpty else { throw RedisError.commandFailed("请输入 field=value，每行一个") }
                var args = ["HSET", draft.key]
                for (f, v) in pairs { args += [f, v] }
                _ = try await client.command(args)
            case .list:
                let items = draft.value.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                var args = ["RPUSH", draft.key]
                args += items
                _ = try await client.command(args)
            case .set:
                let items = draft.value.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                var args = ["SADD", draft.key]
                args += items
                _ = try await client.command(args)
            case .zset:
                let items = draft.value.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                var args = ["ZADD", draft.key]
                for item in items {
                    let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2, let _ = Double(parts[0]) { args += [parts[0], parts[1]] }
                    else { args += ["1", item] }
                }
                _ = try await client.command(args)
            case .stream:
                let pairs = Self.parsePairs(draft.value)
                var args = ["XADD", draft.key, "*"]
                for (f, v) in pairs { args += [f, v] }
                _ = try await client.command(args)
            case .unknown:
                throw RedisError.commandFailed("不支持的类型")
            }
            if draft.ttl > 0 { _ = try? await client.command(["EXPIRE", draft.key, String(draft.ttl)]) }
            await refreshKeys()
            flash("已创建 \(draft.key)")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteKey(_ key: String) async {
        do {
            _ = try await client.command(["DEL", key])
            if selectedKey?.name == key { selectedKey = nil }
            await refreshKeys()
            flash("已删除 \(key)")
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteKeys(_ names: [String]) async {
        guard !names.isEmpty else { return }
        do {
            let args = ["DEL"] + names
            _ = try await client.command(args)
            await refreshKeys()
            flash("已删除 \(names.count) 个键")
        } catch { errorMessage = error.localizedDescription }
    }

    func renameKey(_ old: String, to new: String) async -> Bool {
        guard old != new, !new.isEmpty else { return false }
        do {
            _ = try await client.command(["RENAME", old, new])
            await refreshKeys()
            flash("已重命名为 \(new)")
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func setTTL(_ key: String, seconds: Int) async {
        do {
            if seconds < 0 {
                _ = try await client.command(["PERSIST", key])
                flash("已移除过期时间")
            } else {
                _ = try await client.command(["EXPIRE", key, String(seconds)])
                flash("过期时间已更新")
            }
            await refreshKeys()
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Hash field level operations
    func fetchHashFields(for key: RedisKeyInfo) async -> [(field: String, value: String)] {
        guard key.valueType == .hash else { return [] }
        do {
            let res = try await client.command(["HGETALL", key.name])
            guard case .array(let arr) = res else { return [] }
            var fields: [(field: String, value: String)] = []
            fields.reserveCapacity(arr.count / 2)
            for i in stride(from: 0, to: arr.count - 1, by: 2) {
                fields.append((field: arr[i].stringValue ?? "", value: arr[i + 1].stringValue ?? ""))
            }
            return fields
        } catch {
            return []
        }
    }

    func saveHashField(key: String, oldField: String, newField: String, value: String) async {
        guard !newField.isEmpty else { return }
        do {
            if oldField != newField {
                _ = try await client.command(["HDEL", key, oldField])
            }
            _ = try await client.command(["HSET", key, newField, value])
            await refreshKeys()
            flash("字段已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteHashField(key: String, field: String) async {
        do {
            _ = try await client.command(["HDEL", key, field])
            await refreshKeys()
            flash("字段已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Value read/update
    func fetchValue(for key: RedisKeyInfo) async -> String {
        do {
            switch key.valueType {
            case .string:
                return (try await client.command(["GET", key.name])).stringValue ?? "(nil)"
            case .hash:
                let res = try await client.command(["HGETALL", key.name])
                guard case .array(let arr) = res else { return "" }
                var lines: [String] = []
                for i in stride(from: 0, to: arr.count - 1, by: 2) {
                    lines.append("\(arr[i].stringValue ?? "") = \(arr[i+1].stringValue ?? "")")
                }
                return lines.joined(separator: "\n")
            case .list:
                let res = try await client.command(["LRANGE", key.name, "0", "-1"])
                guard case .array(let arr) = res else { return "" }
                return arr.enumerated().map { "\($0.offset): \($0.element.stringValue ?? "")" }.joined(separator: "\n")
            case .set:
                let res = try await client.command(["SMEMBERS", key.name])
                guard case .array(let arr) = res else { return "" }
                return arr.map { $0.stringValue ?? "" }.joined(separator: "\n")
            case .zset:
                let res = try await client.command(["ZRANGE", key.name, "0", "-1", "WITHSCORES"])
                guard case .array(let arr) = res else { return "" }
                var lines: [String] = []
                for i in stride(from: 0, to: arr.count - 1, by: 2) {
                    lines.append("\(arr[i+1].stringValue ?? ""):\(arr[i].stringValue ?? "")")
                }
                return lines.joined(separator: "\n")
            case .stream:
                let res = try await client.command(["XRANGE", key.name, "-", "+"])
                return res.stringValue ?? "\(res)"
            case .unknown:
                return "未知类型，无法读取"
            }
        } catch { return "读取失败: \(error.localizedDescription)" }
    }

    func updateValue(for key: RedisKeyInfo, text: String) async {
        do {
            switch key.valueType {
            case .string:
                _ = try await client.command(["SET", key.name, text])
            case .hash:
                _ = try await client.command(["DEL", key.name])
                let pairs = Self.parsePairs(text)
                if !pairs.isEmpty {
                    var args = ["HSET", key.name]
                    for (f, v) in pairs { args += [f, v] }
                    _ = try await client.command(args)
                }
            case .list:
                _ = try await client.command(["DEL", key.name])
                let items = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                if !items.isEmpty {
                    let args = ["RPUSH", key.name] + items
                    _ = try await client.command(args)
                }
            case .set:
                _ = try await client.command(["DEL", key.name])
                let items = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                if !items.isEmpty {
                    let args = ["SADD", key.name] + items
                    _ = try await client.command(args)
                }
            case .zset:
                _ = try await client.command(["DEL", key.name])
                let items = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                if !items.isEmpty {
                    var args = ["ZADD", key.name]
                    for item in items {
                        let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
                        if parts.count == 2, let _ = Double(parts[0]) { args += [parts[0], parts[1]] }
                        else { args += ["1", item] }
                    }
                    _ = try await client.command(args)
                }
            default:
                throw RedisError.commandFailed("此类型暂不支持编辑")
            }
            await refreshKeys()
            flash("已保存 \(key.name)")
        } catch { errorMessage = error.localizedDescription }
    }

    static func parsePairs(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { return (parts[0], parts[1]) }
            let alt = line.split(separator: ":", maxSplits: 1).map(String.init)
            if alt.count == 2 { return (alt[0], alt[1]) }
            return nil
        }
    }

    // MARK: - Messages
    private func flash(_ message: String) {
        successMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if successMessage == message { successMessage = nil }
        }
    }
}
