/// AppConnection.swift

import AppKit
import Foundation
import MCP

/// Why the app could not be asked, or what it answered instead of a result.
public struct AppError: Error, Equatable {
    public let code: String
    public let message: String
}

/// Asks the running app over its control socket, one connection for each request.
public struct AppConnection: Sendable {
    /// The version of the control protocol; `ControlRequestHandler.version` in the app is the same number.
    public static let version = 1
    /// How long the app may take to answer. A batch of moves waits for each window to come to rest.
    static let replySeconds = 120
    static let replyBytes = 16 << 20

    let socketPath: String
    let bundleId: String

    /// - Parameter socketPath: The socket; by default the one in the app's Application Support folder
    public init(bundleId: String, socketPath: String? = nil) {
        self.bundleId = bundleId
        self.socketPath = socketPath ?? URL.applicationSupportDirectory
            .appending(components: bundleId, "control.sock").path(percentEncoded: false)
    }

    /// The bundle identifier of the app that holds `executable` in its `Contents/Helpers`; nil outside one.
    public static func enclosingBundleId(of executable: URL) -> String? {
        let contents = executable.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        guard let data = try? Data(contentsOf: contents.appending(component: "Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    /// The `result` of the app's reply. Blocks for as long as the app takes, so it is not for the main actor.
    public func call(_ tool: String, arguments: [String: Value]) throws(AppError) -> Value {
        let request: Value = ["version": .int(Self.version), "tool": .string(tool), "arguments": .object(arguments)]
        let reply: Data
        do {
            reply = try exchange(try JSONEncoder().encode(request))
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError(code: "internal", message: "The request could not be written: \(error.localizedDescription)")
        }
        guard case .object(let fields)? = try? JSONDecoder().decode(Value.self, from: reply) else {
            throw AppError(code: "bad_reply", message: reply.isEmpty
                ? "Zectangle closed the connection without an answer. Control by assistants may just have been turned off."
                : "Zectangle's answer could not be read.")
        }
        guard fields["version"] == .int(Self.version) else {
            throw AppError(code: "version_mismatch", message: "Zectangle and this helper speak different versions of the protocol. Restart Zectangle, then the assistant.")
        }
        if let result = fields["result"] { return result }
        let error = fields["error"]?.objectValue
        throw AppError(code: error?["code"]?.stringValue ?? "bad_reply",
                       message: error?["message"]?.stringValue ?? "Zectangle's answer held neither a result nor an error.")
    }

    /// What to say when nothing answers at the socket.
    static func unreachable(isAppRunning: Bool) -> AppError {
        isAppRunning
            ? AppError(code: "control_off", message: "Zectangle is running but does not let AI assistants control windows. The user can turn on \"Allow AI assistants to control windows\" in Zectangle's settings, under App Settings.")
            : AppError(code: "app_not_running", message: "Zectangle is not running. Open it, then try again.")
    }

    private func exchange(_ request: Data) throws(AppError) -> Data {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard socketPath.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw AppError(code: "bad_socket", message: "The path \(socketPath) is too long for a socket.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: socketPath.utf8) }
        let connection = socket(AF_UNIX, SOCK_STREAM, 0)
        guard connection >= 0 else { throw Self.failure("make a socket") }
        defer { close(connection) }
        var on: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: Self.replySeconds, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(connection, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            guard [ENOENT, ECONNREFUSED].contains(errno) else { throw Self.failure("reach Zectangle") }
            throw Self.unreachable(isAppRunning: !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty)
        }

        // A write that fails part way is not the end: the app may have refused the request and said why.
        let line = request + Data("\n".utf8)
        line.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(connection, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno == EINTR { continue }
                if count <= 0 { return }
                sent += count
            }
        }

        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(connection, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN {
                throw AppError(code: "timed_out", message: "Zectangle did not answer in time.")
            }
            guard count > 0 else { return reply }
            reply.append(contentsOf: buffer[..<count])
            guard reply.count <= Self.replyBytes else {
                throw AppError(code: "bad_reply", message: "Zectangle's answer is too long.")
            }
        }
    }

    private static func failure(_ what: String) -> AppError {
        AppError(code: "bad_socket", message: "Cannot \(what): \(String(cString: strerror(errno))).")
    }
}
