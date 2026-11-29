import Foundation
@preconcurrency import Network

// MARK: - RESP value
enum RESPValue {
    case simple(String)
    case error(String)
    case integer(Int64)
    case bulk(String?)
    case array([RESPValue])

    var stringValue: String? {
        switch self {
        case .simple(let s), .error(let s): return s
        case .bulk(let s): return s
        case .integer(let i): return String(i)
        case .array: return nil
        }
    }
    var intValue: Int64? {
        switch self {
        case .integer(let i): return i
        case .bulk(let s): return s.flatMap { Int64($0) }
        case .simple(let s): return Int64(s)
        default: return nil
        }
    }
}

enum RedisError: LocalizedError {
    case connectionFailed(String)
    case authFailed(String)
    case commandFailed(String)
    case notConnected
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let m): return "连接失败: \(m)"
        case .authFailed(let m): return "认证失败: \(m)"
        case .commandFailed(let m): return m
        case .notConnected: return "未连接到 Redis"
        case .invalidResponse: return "无效的服务端响应"
        }
    }
}

// MARK: - RESP encoder / decoder
struct RESPEncoder {
    static func encode(_ args: [String]) -> Data {
        var data = Data()
        data.append("*\(args.count)\r\n".data(using: .utf8)!)
        for arg in args {
            let bytes = Array(arg.utf8)
            data.append("$\(bytes.count)\r\n".data(using: .utf8)!)
            data.append(contentsOf: bytes)
            data.append("\r\n".data(using: .utf8)!)
        }
        return data
    }
}

struct RESPDecoder {
    private let bytes: [UInt8]
    private var index: Int = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    /// Number of bytes consumed after a successful decode.
    var consumed: Int { index }

    mutating func decode() throws -> RESPValue {
        guard index < bytes.count else { throw RedisError.invalidResponse }
        let marker = bytes[index]; index += 1
        switch marker {
        case UInt8(ascii: "+"):
            return .simple(try readLine())
        case UInt8(ascii: "-"):
            return .error(try readLine())
        case UInt8(ascii: ":"):
            let line = try readLine()
            guard let i = Int64(line) else { throw RedisError.invalidResponse }
            return .integer(i)
        case UInt8(ascii: "$"):
            let line = try readLine()
            guard let len = Int(line) else { throw RedisError.invalidResponse }
            if len < 0 { return .bulk(nil) }
            guard index + len + 2 <= bytes.count else { throw RedisError.invalidResponse }
            let str = String(bytes: bytes[index..<(index + len)], encoding: .utf8) ?? ""
            index += len
            guard bytes[index] == 13 && bytes[index + 1] == 10 else { throw RedisError.invalidResponse }
            index += 2
            return .bulk(str)
        case UInt8(ascii: "*"):
            let line = try readLine()
            guard let count = Int(line) else { throw RedisError.invalidResponse }
            if count < 0 { return .array([]) }
            var arr: [RESPValue] = []
            arr.reserveCapacity(min(count, 1_000_000))
            for _ in 0..<count { arr.append(try decode()) }
            return .array(arr)
        default:
            throw RedisError.invalidResponse
        }
    }

    private mutating func readLine() throws -> String {
        guard index < bytes.count else { throw RedisError.invalidResponse }
        let start = index
        while index + 1 < bytes.count {
            if bytes[index] == 13 && bytes[index + 1] == 10 {
                let str = String(bytes: bytes[start..<index], encoding: .utf8) ?? ""
                index += 2
                return str
            }
            index += 1
        }
        throw RedisError.invalidResponse
    }
}

// MARK: - One-shot continuation with timeout
private final class OneShotContinuation<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var timer: DispatchSourceTimer?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resolve(_ result: Result<T, Error>) {
        lock.lock()
        guard let cont = continuation else { lock.unlock(); return }
        continuation = nil
        timer?.cancel()
        timer = nil
        lock.unlock()
        switch result {
        case .success(let value): cont.resume(returning: value)
        case .failure(let error): cont.resume(throwing: error)
        }
    }

    func setTimeout(_ seconds: TimeInterval, error: Error) {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [weak self] in
            self?.resolve(.failure(error))
        }
        lock.lock()
        self.timer = timer
        lock.unlock()
        timer.resume()
    }
}

// MARK: - Pending command
private final class PendingCommand: @unchecked Sendable {
    let data: Data
    let continuation: CheckedContinuation<RESPValue, Error>
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var resolved = false

    init(data: Data, continuation: CheckedContinuation<RESPValue, Error>, timeout: TimeInterval = 20) {
        self.data = data
        self.continuation = continuation
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { [weak self] in
            self?.finish(.failure(RedisError.commandFailed("命令超时")))
        }
        self.timer = timer
        timer.resume()
    }

    func finish(_ result: Result<RESPValue, Error>) {
        lock.lock()
        guard !resolved else { lock.unlock(); return }
        resolved = true
        timer?.cancel()
        lock.unlock()
        switch result {
        case .success(let value): continuation.resume(returning: value)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

// MARK: - Redis client over TCP (Network.framework)
final class RedisClient {
    private let queue = DispatchQueue(label: "com.oaife.redis.client")
    private let lock = NSLock()
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var pending: [PendingCommand] = []
    private var inFlight: PendingCommand?
    private var connected = false

    struct Config {
        var host: String
        var port: UInt16
        var password: String?
    }

    var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return connected
    }

    private func setConnection(_ conn: NWConnection?) {
        lock.lock()
        self.connection = conn
        lock.unlock()
    }

    private func setConnected(_ value: Bool) {
        lock.lock()
        self.connected = value
        lock.unlock()
    }

    // MARK: Connection
    func connect(config: Config) async throws {
        disconnect()

        let conn = NWConnection(host: NWEndpoint.Host(config.host),
                                port: NWEndpoint.Port(integerLiteral: config.port),
                                using: .tcp)
        setConnection(conn)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let gate = OneShotContinuation(cont)
            gate.setTimeout(8, error: RedisError.connectionFailed("连接超时"))
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.resolve(.success(()))
                case .failed(let error):
                    gate.resolve(.failure(RedisError.connectionFailed(error.localizedDescription)))
                case .cancelled:
                    gate.resolve(.failure(RedisError.connectionFailed("连接已取消")))
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
        }

        setConnected(true)
        startReceiveLoop()

        if let password = config.password, !password.isEmpty {
            do {
                _ = try await command(["AUTH", password])
            } catch {
                disconnect()
                throw RedisError.authFailed(error.localizedDescription)
            }
        }
        do {
            _ = try await command(["PING"])
        } catch {
            disconnect()
            throw error
        }
    }

    func disconnect() {
        failAll(RedisError.notConnected)
    }

    // MARK: Commands
    func command(_ args: [String]) async throws -> RESPValue {
        let data = RESPEncoder.encode(args)
        let value = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RESPValue, Error>) in
            enqueue(PendingCommand(data: data, continuation: cont))
        }
        if case .error(let message) = value {
            throw RedisError.commandFailed(message)
        }
        return value
    }

    private func enqueue(_ item: PendingCommand) {
        lock.lock()
        guard let conn = connection, connected else {
            lock.unlock()
            item.finish(.failure(RedisError.notConnected))
            return
        }
        if inFlight == nil {
            inFlight = item
            lock.unlock()
            send(item, on: conn)
        } else {
            pending.append(item)
            lock.unlock()
        }
    }

    private func send(_ item: PendingCommand, on conn: NWConnection) {
        conn.send(content: item.data, completion: .contentProcessed { [weak self] error in
            if let error = error {
                self?.failAll(RedisError.connectionFailed(error.localizedDescription))
            }
        })
    }

    // MARK: Receive loop
    private func startReceiveLoop() {
        lock.lock()
        guard let conn = connection, connected else {
            lock.unlock()
            return
        }
        lock.unlock()

        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self = self else { return }

            var completions: [(PendingCommand, Result<RESPValue, Error>)] = []
            var nextToSend: (PendingCommand, NWConnection)?

            self.lock.lock()
            if let content = content, !content.isEmpty {
                self.receiveBuffer.append(content)
            }

            while let current = self.inFlight, !self.receiveBuffer.isEmpty {
                var decoder = RESPDecoder(self.receiveBuffer)
                do {
                    let value = try decoder.decode()
                    self.receiveBuffer.removeSubrange(0..<decoder.consumed)
                    self.inFlight = nil
                    completions.append((current, .success(value)))
                    if let next = self.pending.first {
                        self.pending.removeFirst()
                        self.inFlight = next
                        nextToSend = (next, conn)
                    }
                } catch {
                    // Incomplete RESP frame: wait for more bytes.
                    break
                }
            }

            if error != nil || isComplete {
                self.connected = false
                self.connection = nil
                nextToSend = nil
                let message = error?.localizedDescription ?? "连接已关闭"
                if let current = self.inFlight {
                    completions.append((current, .failure(RedisError.connectionFailed(message))))
                    self.inFlight = nil
                }
                for item in self.pending {
                    completions.append((item, .failure(RedisError.connectionFailed(message))))
                }
                self.pending.removeAll()
                self.receiveBuffer.removeAll()
            }
            self.lock.unlock()

            for (item, result) in completions {
                item.finish(result)
            }
            if let (next, conn) = nextToSend {
                self.send(next, on: conn)
            }
            if error == nil && !isComplete {
                self.startReceiveLoop()
            }
        }
    }

    private func failAll(_ error: Error) {
        lock.lock()
        let conn = connection
        connection = nil
        connected = false
        var items: [PendingCommand] = []
        if let current = inFlight {
            items.append(current)
            inFlight = nil
        }
        items.append(contentsOf: pending)
        pending.removeAll()
        receiveBuffer.removeAll()
        lock.unlock()

        conn?.cancel()
        items.forEach { $0.finish(.failure(error)) }
    }
}
