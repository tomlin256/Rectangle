/// ControlServer.swift

import Foundation

/// Why the control socket could not be opened.
struct ControlServerError: Error, Equatable, CustomStringConvertible {
    let description: String
}

/// Answers requests on a Unix socket that only this user can open.
///
/// A connection carries one request and one reply, each a single line that ends with a newline. The bytes
/// between are the handler's business. Connections are read and written off the main thread; the handler is
/// called on it.
final class ControlServer {
    /// Called on the main thread with a request; calls back once, from any thread, with the reply.
    typealias Handler = (Data, @escaping (Data) -> Void) -> Void

    struct Limits {
        /// The longest request, without its newline.
        var requestBytes = 1 << 20
        /// How long a peer may take to send its request.
        var requestSeconds: TimeInterval = 5
        /// How long a peer may take to read the reply.
        var replySeconds: TimeInterval = 5
        /// How many connections are served at once; one more is closed unanswered.
        var connections = 16
    }

    let path: String
    private let limits: Limits
    private let isAllowed: (uid_t) -> Bool
    private let handler: Handler
    /// What is sent back for a request that never reaches the handler.
    private let refusal: (ControlError) -> Data

    private let queue = DispatchQueue(label: "Zectangle.ControlServer")
    private let workers = DispatchQueue(label: "Zectangle.ControlServer.connections", attributes: .concurrent)
    /// Used on `queue` only.
    private var open = 0
    private var source: DispatchSourceRead?
    private var inode: ino_t?

    var isRunning: Bool { source != nil }

    /// - Parameter isAllowed: Whether a process of this user may connect; by default the user of this process
    init(path: String, limits: Limits = Limits(), isAllowed: @escaping (uid_t) -> Bool = { $0 == getuid() },
         refusal: @escaping (ControlError) -> Data, handler: @escaping Handler) {
        self.path = path
        self.limits = limits
        self.isAllowed = isAllowed
        self.refusal = refusal
        self.handler = handler
    }

    deinit { stop() }

    /// Opens the socket, making its folder when there is none. A socket that a crash left behind is replaced;
    /// one that is being listened on, and a file that is no socket, are left alone and reported.
    func start() throws {
        guard !isRunning else { return }
        var address = try Self.address(of: path)
        let folder = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw ControlServerError(description: "Cannot make \(folder): \(error.localizedDescription)")
        }
        try removeStaleSocket(&address)

        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw Self.failure("Cannot make a socket") }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        guard Self.withAddress(&address, { bind(listener, $0, $1) }) == 0 else {
            defer { close(listener) }
            throw Self.failure("Cannot open \(path)")
        }
        var status = stat()
        guard chmod(path, 0o600) == 0, lstat(path, &status) == 0, listen(listener, 16) == 0 else {
            defer {
                close(listener)
                unlink(path)
            }
            throw Self.failure("Cannot listen on \(path)")
        }
        inode = status.st_ino

        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll(listener) }
        source.setCancelHandler { close(listener) }
        self.source = source
        source.resume()
    }

    /// Closes the socket and removes its file, unless another process has put its own there.
    func stop() {
        guard let source else { return }
        self.source = nil
        source.cancel()
        var status = stat()
        if lstat(path, &status) == 0, status.st_ino == inode { unlink(path) }
        inode = nil
    }

    // MARK: - Opening

    private func removeStaleSocket(_ address: inout sockaddr_un) throws {
        var status = stat()
        guard lstat(path, &status) == 0 else { return }
        guard status.st_mode & S_IFMT == S_IFSOCK else {
            throw ControlServerError(description: "\(path) is in the way: it is not a socket.")
        }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw Self.failure("Cannot make a socket") }
        defer { close(probe) }
        guard Self.withAddress(&address, { connect(probe, $0, $1) }) != 0 else {
            throw ControlServerError(description: "Another running copy of the app is already listening on \(path).")
        }
        guard errno == ECONNREFUSED else { throw Self.failure("Cannot tell whether \(path) is in use") }
        guard unlink(path) == 0 else { throw Self.failure("Cannot remove the old \(path)") }
    }

    private static func address(of path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            throw ControlServerError(description: "The path \(path) is too long for a socket: it may have \(capacity - 1) bytes.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    private static func withAddress(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func failure(_ what: String) -> ControlServerError {
        ControlServerError(description: "\(what): \(String(cString: strerror(errno))).")
    }

    // MARK: - Connections

    private func acceptAll(_ listener: Int32) {
        while true {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else {
                if errno == EINTR { continue }
                return
            }
            _ = fcntl(connection, F_SETFD, FD_CLOEXEC)
            var on: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // Reads and writes wait in `poll`, which has a deadline.
            _ = fcntl(connection, F_SETFL, O_NONBLOCK)
            var user = uid_t.max, group = gid_t.max
            guard getpeereid(connection, &user, &group) == 0, isAllowed(user), open < limits.connections else {
                close(connection)
                continue
            }
            open += 1
            workers.async { [self] in serve(connection) }
        }
    }

    private func serve(_ connection: Int32) {
        func finish(_ reply: Data?) {
            if let reply { write(reply + [UInt8(ascii: "\n")], to: connection) }
            close(connection)
            queue.async { self.open -= 1 }
        }
        switch readLine(from: connection) {
        case .failure(let error): finish(refusal(error))
        case .success(nil): finish(nil)
        case .success(let request?):
            DispatchQueue.main.async { [self] in
                guard isRunning else { return workers.async { finish(nil) } }
                handler(request) { reply in self.workers.async { finish(reply) } }
            }
        }
    }

    /// The first line that arrives, without its newline; nil when the peer closes having sent nothing.
    private func readLine(from connection: Int32) -> Result<Data?, ControlError> {
        let deadline = Date(timeIntervalSinceNow: limits.requestSeconds)
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            guard Self.wait(for: connection, events: POLLIN, until: deadline) else {
                return .failure(ControlError(code: "request_incomplete", message: "The request did not arrive in time."))
            }
            let count = read(connection, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return .success(nil)
            }
            if count == 0 {
                return line.isEmpty ? .success(nil)
                    : .failure(ControlError(code: "request_incomplete", message: "The request ended without a newline."))
            }
            let part = buffer[..<count]
            let end = part.firstIndex(of: UInt8(ascii: "\n"))
            line.append(contentsOf: part[..<(end ?? count)])
            guard line.count <= limits.requestBytes else {
                return .failure(ControlError(code: "request_too_large", message: "A request may have \(limits.requestBytes) bytes."))
            }
            if end != nil { return .success(line) }
        }
    }

    private func write(_ data: Data, to connection: Int32) {
        let deadline = Date(timeIntervalSinceNow: limits.replySeconds)
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count, Self.wait(for: connection, events: POLLOUT, until: deadline) {
                let count = Darwin.write(connection, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno != EINTR, errno != EAGAIN { return }
                sent += max(0, count)
            }
        }
    }

    /// Whether `connection` is ready before `deadline`. One the peer has closed is ready: the call that
    /// follows finds that out.
    private static func wait(for connection: Int32, events: Int32, until deadline: Date) -> Bool {
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return false }
            var descriptor = pollfd(fd: connection, events: Int16(events), revents: 0)
            let ready = poll(&descriptor, 1, Int32((left * 1000).rounded(.up)))
            if ready > 0 { return true }
            if ready < 0, errno != EINTR { return false }
        }
    }
}
