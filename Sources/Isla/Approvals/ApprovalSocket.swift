import Foundation
import IslandCore

/// Local channel between the `--permission-hook` helper and the running app: a Unix socket
/// only this user can open. It carries requests in and decisions out; nothing sent through it
/// can approve anything, only a click on Isla's card does.
///
/// Wire format: "<source> <byte count>\n<hook payload>", answered with the hook output (or
/// nothing) and a close.
enum ApprovalSocket {
    static var defaultPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Isla/approvals.sock").path
    }
    static let maxPayload = 2_000_000

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func connectOrBind(_ fd: Int32, _ address: sockaddr_un, _ call: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                call(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }

    static func makeSocket() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        if fd >= 0 { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) }
        return fd
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = write(fd, buffer.baseAddress! + sent, buffer.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    static func setReceiveTimeout(_ fd: Int32, seconds: Int) {
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// The helper mode run by the hook. Any failure prints nothing, so the app asks as usual.
enum ApprovalHook {
    static func run(_ sourceName: String) -> Never {
        if let source = AlertSource(rawValue: sourceName) {
            let payload = FileHandle.standardInput.readDataToEndOfFile()
            if let answer = exchange(source: source, payload: payload), !answer.isEmpty {
                FileHandle.standardOutput.write(answer)
            }
        }
        exit(0)
    }

    /// Hands a question over and leaves. Never prints: it must not affect the tool call.
    static func notify(_ sourceName: String) -> Never {
        if let source = AlertSource(rawValue: sourceName) {
            _ = exchange(source: source, payload: FileHandle.standardInput.readDataToEndOfFile(), timeout: 3)
        }
        exit(0)
    }

    static func exchange(source: AlertSource, payload: Data, path: String = ApprovalSocket.defaultPath, timeout: Int = 95) -> Data? {
        guard payload.count <= ApprovalSocket.maxPayload, let address = ApprovalSocket.address(path) else { return nil }
        let fd = ApprovalSocket.makeSocket()
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard ApprovalSocket.connectOrBind(fd, address, { connect($0, $1, $2) }) else { return nil }
        ApprovalSocket.setReceiveTimeout(fd, seconds: timeout)
        var message = Data("\(source.rawValue) \(payload.count)\n".utf8)
        message.append(payload)
        guard ApprovalSocket.writeAll(fd, message) else { return nil }
        var answer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count == 0 { return answer }
            if count < 0 { return nil }
            answer.append(contentsOf: chunk[0..<count])
        }
    }
}

/// One waiting hook. `answer` replies and closes; `onGone` fires if the hook gives up first.
final class ApprovalConnection: @unchecked Sendable {
    private let lock = NSLock()
    private let fd: Int32
    private var finished = false
    private var watcher: DispatchSourceRead?

    init(fd: Int32) { self.fd = fd }

    func watch(onGone: @escaping @Sendable () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self] in
            // The hook sends nothing after its request, so readable means it closed.
            if self?.finish(nil) == true { onGone() }
        }
        let descriptor = fd
        source.setCancelHandler { close(descriptor) }
        watcher = source
        source.resume()
    }

    func answer(_ data: Data?) { _ = finish(data) }

    private func finish(_ data: Data?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        if let data { _ = ApprovalSocket.writeAll(fd, data) }
        shutdown(fd, SHUT_RDWR)
        if let watcher { watcher.cancel() } else { close(fd) }
        watcher = nil
        return true
    }
}

final class ApprovalServer: @unchecked Sendable {
    typealias Handler = @Sendable (AlertSource, Data, ApprovalConnection) -> Void
    private let path: String
    private let handler: Handler
    private var listener: Int32 = -1
    private var acceptor: DispatchSourceRead?

    init(path: String = ApprovalSocket.defaultPath, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    @discardableResult func start() -> Bool {
        guard listener < 0, let address = ApprovalSocket.address(path) else { return false }
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = ApprovalSocket.makeSocket()
        guard fd >= 0 else { return false }
        guard ApprovalSocket.connectOrBind(fd, address, { bind($0, $1, $2) }),
              chmod(path, 0o600) == 0, listen(fd, 8) == 0 else { close(fd); return false }
        listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        let handler = handler
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            DispatchQueue.global(qos: .userInitiated).async { Self.receive(client, handler: handler) }
        }
        source.setCancelHandler { close(fd) }
        acceptor = source
        source.resume()
        return true
    }

    func stop() {
        guard listener >= 0 else { return }
        acceptor?.cancel()
        acceptor = nil
        listener = -1
        unlink(path)
    }

    private static func receive(_ fd: Int32, handler: Handler) {
        var user = uid_t(), group = gid_t()
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else { close(fd); return }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        ApprovalSocket.setReceiveTimeout(fd, seconds: 5)
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            if let newline = received.firstIndex(of: 10) {
                let header = String(decoding: received[..<newline], as: UTF8.self).split(separator: " ")
                guard header.count == 2, let source = AlertSource(rawValue: String(header[0])),
                      let length = Int(header[1]), (0...ApprovalSocket.maxPayload).contains(length) else { break }
                let body = received[received.index(after: newline)...]
                if body.count >= length {
                    handler(source, Data(body.prefix(length)), ApprovalConnection(fd: fd))
                    return
                }
            } else if received.count > 64 { break }
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 { break }
            received.append(contentsOf: chunk[0..<count])
        }
        close(fd)
    }
}
