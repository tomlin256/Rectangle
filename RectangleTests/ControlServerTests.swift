/// ControlServerTests.swift

import XCTest
@testable import Rectangle

/// A folder for one test's socket, short enough for a socket's path.
private final class SocketFolder {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("zc-\(UUID().uuidString.prefix(8))")
    var socket: String { url.appendingPathComponent("control.sock").path }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func unixAddress(_ path: String) -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    return address
}

private func withSockaddr(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
    var address = unixAddress(path)
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

extension XCTestCase {
    /// Connects to `path`, sends `bytes` and returns all that comes back until the server closes; nil when
    /// nothing is listening. The main run loop turns meanwhile, since the server's handler runs on it.
    fileprivate func exchange(_ path: String, _ bytes: Data, closesSending: Bool = false) -> Data? {
        let done = expectation(description: "the server closed the connection")
        var received: Data?
        DispatchQueue.global().async {
            defer { done.fulfill() }
            let client = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(client) }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            guard withSockaddr(path, { connect(client, $0, $1) }) == 0 else { return }
            _ = bytes.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            if closesSending { shutdown(client, SHUT_WR) }
            var reply = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = read(client, &buffer, buffer.count), count > 0 { reply.append(contentsOf: buffer[..<count]) }
            received = reply
        }
        wait(for: [done], timeout: 30)
        return received
    }
}

final class ControlServerTests: XCTestCase {

    private let folder = SocketFolder()
    private var requests: [Data] = []

    private func server(limits: ControlServer.Limits = .init(), isAllowed: @escaping (uid_t) -> Bool = { $0 == getuid() }) -> ControlServer {
        ControlServer(path: folder.socket, limits: limits, isAllowed: isAllowed, refusal: { Data($0.code.utf8) }) { [unowned self] request, reply in
            XCTAssertTrue(Thread.isMainThread)
            requests.append(request)
            reply(Data("got ".utf8) + request)
        }
    }

    private var mode: mode_t? {
        var status = stat()
        return lstat(folder.socket, &status) == 0 ? status.st_mode & 0o777 : nil
    }

    func testARequestIsAnsweredOnItsOwnConnection() throws {
        let server = server()
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data("got one\n".utf8))
        XCTAssertEqual(exchange(folder.socket, Data("two\nignored\n".utf8)), Data("got two\n".utf8))
        XCTAssertEqual(requests, [Data("one".utf8), Data("two".utf8)])
    }

    func testOnlyThisUserMayOpenTheSocketAndItsFolder() throws {
        let server = server()
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(mode, 0o600)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
    }

    func testAnotherUsersProcessIsNotAnswered() throws {
        var asked: [uid_t] = []
        let server = server(isAllowed: { asked.append($0); return false })
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data())
        XCTAssertEqual(asked, [getuid()])
        XCTAssertEqual(requests, [])
    }

    func testAnOversizedRequestIsRefused() throws {
        let server = server(limits: .init(requestBytes: 10))
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data(repeating: 65, count: 11) + Data("\n".utf8)), Data("request_too_large\n".utf8))
        XCTAssertEqual(exchange(folder.socket, Data(repeating: 65, count: 11)), Data("request_too_large\n".utf8), "without waiting for the end")
        XCTAssertEqual(requests, [])
        XCTAssertEqual(exchange(folder.socket, Data(repeating: 65, count: 10) + Data("\n".utf8))?.count, 15)
    }

    func testARequestThatDoesNotEndIsRefused() throws {
        let server = server()
        try server.start()
        XCTAssertEqual(exchange(folder.socket, Data("half".utf8), closesSending: true), Data("request_incomplete\n".utf8))
        XCTAssertEqual(exchange(folder.socket, Data(), closesSending: true), Data(), "nothing asked, nothing answered")
        server.stop()

        let impatient = self.server(limits: .init(requestSeconds: 0))
        try impatient.start()
        defer { impatient.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("half".utf8)), Data("request_incomplete\n".utf8))
        XCTAssertEqual(requests, [])
    }

    func testMoreConnectionsThanAreServedAtOnceAreClosed() throws {
        let server = server(limits: .init(connections: 0))
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data())
    }

    func testStoppingRemovesTheSocketAndItCanStartAgain() throws {
        let server = server()
        try server.start()
        server.stop()
        XCTAssertNil(mode)
        XCTAssertNil(exchange(folder.socket, Data("one\n".utf8)))
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data("got one\n".utf8))
    }

    func testASocketLeftByACrashIsReplaced() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        // Closed without being removed, as when its process dies.
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertEqual(withSockaddr(folder.socket) { Darwin.bind(stale, $0, $1) }, 0)
        close(stale)
        XCTAssertNotNil(mode)

        let server = server()
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data("got one\n".utf8))
    }

    func testASocketInUseAndAnotherFileAreLeftAlone() throws {
        let running = server()
        try running.start()
        XCTAssertThrowsError(try server().start()) { XCTAssertTrue("\($0)".contains("already listening"), "\($0)") }
        XCTAssertEqual(exchange(folder.socket, Data("one\n".utf8)), Data("got one\n".utf8), "the first still answers")
        running.stop()

        try Data("mine".utf8).write(to: URL(fileURLWithPath: folder.socket))
        XCTAssertThrowsError(try server().start()) { XCTAssertTrue("\($0)".contains("not a socket"), "\($0)") }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: folder.socket)), Data("mine".utf8))
    }

    func testAPathTooLongForASocketIsReported() {
        let path = folder.url.path + "/" + String(repeating: "x", count: 104)
        let server = ControlServer(path: path, refusal: { _ in Data() }, handler: { _, _ in })
        XCTAssertThrowsError(try server.start()) { XCTAssertTrue("\($0)".contains("too long"), "\($0)") }
        XCTAssertFalse(server.isRunning)
    }
}

final class ControlRequestHandlerTests: XCTestCase {

    private var moved: [CGRect] = []

    private func handler() -> ControlRequestHandler {
        let window = ControlTestWindow(id: 7, frame: CGRect(x: 10, y: 50, width: 400, height: 300))
        var environment = WindowControl.Environment()
        environment.isTrusted = { true }
        environment.includesTitles = { false }
        environment.windows = { _ in
            [ControlWindow(id: 7, element: window, app: "Editor", bundleId: nil, title: nil, frame: window.current)]
        }
        environment.positions = { nil }
        environment.history = WindowHistory()
        environment.modes = { [SnapModes.rectangle] }
        environment.activeModeId = { SnapModes.rectangle.id }
        environment.place = { [unowned self] window, _, target in
            guard case .frame(let rect) = target.placement else { return }
            window.setFrame(rect.screenFlipped)
            moved.append(window.frame)
        }
        environment.schedule = { _, body in body() }
        return ControlRequestHandler(control: WindowControl(environment: environment))
    }

    private func reply(_ request: String) throws -> [String: Any] {
        var replies: [Data] = []
        handler().handle(Data(request.utf8)) { replies.append($0) }
        XCTAssertEqual(replies.count, 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(replies.first)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, ControlRequestHandler.version)
        XCTAssertNotEqual(object["result"] == nil, object["error"] == nil, "a result or an error")
        return object
    }

    private func error(_ request: String) throws -> (code: String, message: String) {
        let error = try XCTUnwrap(reply(request)["error"] as? [String: String])
        return (try XCTUnwrap(error["code"]), try XCTUnwrap(error["message"]))
    }

    func testEveryToolAnswers() throws {
        for tool in ControlRequestHandler.Tool.allCases where ![.moveWindows, .undoLastMove, .setSnapMode].contains(tool) {
            XCTAssertNotNil(try reply(#"{"version":1,"tool":"\#(tool.rawValue)"}"#)["result"], tool.rawValue)
        }
        XCTAssertEqual(try error(#"{"version":1,"tool":"undo_last_move"}"#).code, "nothing_to_undo")
        let mode = SnapModes.rectangle.id
        let change = try reply(#"{"version":1,"tool":"set_snap_mode","arguments":{"snap_mode":"\#(mode)"}}"#)["result"] as? [String: String]
        XCTAssertEqual(change, ["snap_mode": mode, "previous_snap_mode": mode])
    }

    func testAMoveIsReadAndItsOutcomeWrittenInSnakeCase() throws {
        let frame = #"{"x":20,"y":60,"width":500,"height":400}"#
        let result = try reply(#"{"version":1,"tool":"move_windows","arguments":{"moves":[{"window_id":7,"frame":\#(frame)}]}}"#)["result"] as? [String: Any]
        let outcome = try XCTUnwrap((result?["moves"] as? [[String: Any]])?.first)
        XCTAssertEqual(moved, [CGRect(x: 20, y: 60, width: 500, height: 400)])
        XCTAssertEqual(outcome["window_id"] as? Int, 7)
        XCTAssertEqual(outcome["status"] as? String, "placed")
        XCTAssertEqual(outcome["requested_frame"] as? [String: Double], ["x": 20, "y": 60, "width": 500, "height": 400])
    }

    func testMalformedRequestsAreRefusedWithThePlaceNamed() throws {
        XCTAssertEqual(try error("not json").code, "invalid_arguments")
        XCTAssertEqual(try error("[]").code, "invalid_arguments")
        XCTAssertEqual(try error(#"{"version":1}"#).code, "unknown_tool")
        XCTAssertEqual(try error(#"{"version":1,"tool":"close_windows"}"#).code, "unknown_tool")
        func moves(_ arguments: String) throws -> (code: String, message: String) {
            try error(#"{"version":1,"tool":"move_windows","arguments":\#(arguments)}"#)
        }
        XCTAssertTrue(try error(#"{"version":1,"tool":"move_windows"}"#).message.contains("arguments is missing"))
        XCTAssertTrue(try moves(#"{"moves":[{"window_id":7,"action":"leftHalf"},{"action":"leftHalf"}]}"#).message.contains("arguments.moves[1].window_id is missing"))
        XCTAssertTrue(try moves(#"{"moves":[{"window_id":"7"}]}"#).message.contains("arguments.moves[0].window_id has the wrong type"))
        XCTAssertEqual(try moves(#"{"moves":[{"window_id":-1}]}"#).code, "invalid_arguments")
        XCTAssertEqual(moved, [])
    }

    func testAnotherVersionIsRefusedWhateverElseTheRequestHolds() throws {
        let refused = try error(#"{"version":2,"tool":"list_windows"}"#)
        XCTAssertEqual(refused.code, "version_mismatch")
        XCTAssertTrue(refused.message.contains("version 2"))
        XCTAssertEqual(try error(#"{"version":2,"calls":[]}"#).code, "version_mismatch")
    }
}

final class AssistantControlTests: XCTestCase {

    private let folder = SocketFolder()
    private let center = NotificationCenter()
    private var isOn = false

    private func control() -> AssistantControl {
        AssistantControl(isOn: { [unowned self] in isOn }, path: { [folder] in folder.socket }, center: center)
    }

    private let request = Data(#"{"version":1,"tool":"list_screens"}"#.utf8) + Data("\n".utf8)

    func testBothSettingsAreOffByDefaultAndStayOutOfConfigurationFiles() {
        XCTAssertFalse(BoolDefault(key: "assistantControl-\(UUID())").enabled)
        for (setting, name) in [(Defaults.assistantControl, "assistantControl"), (Defaults.assistantWindowTitles, "assistantWindowTitles")] {
            XCTAssertEqual(setting.key, name)
            XCTAssertFalse(Defaults.array.contains { $0.key == name })
            XCTAssertEqual(SettingsCatalog.entries.first { $0.key == name }?.defaultValue.bool, false)
        }
    }

    func testNothingListensWhenOffAndTheSocketFollowsTheSetting() throws {
        let control = control()
        control.start()
        XCTAssertFalse(control.isListening)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path), "not even a folder")
        XCTAssertNil(exchange(folder.socket, request))

        isOn = true
        Notification.Name.configImported.post(center: center)
        XCTAssertTrue(control.isListening)
        let reply = try XCTUnwrap(exchange(folder.socket, request))
        XCTAssertNotNil((try JSONSerialization.jsonObject(with: reply) as? [String: Any])?["result"])

        isOn = false
        control.reload()
        XCTAssertFalse(control.isListening)
        XCTAssertNil(exchange(folder.socket, request))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.socket))
    }

    func testTheSocketGoesWhenTheAppQuits() {
        isOn = true
        let control = control()
        control.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.socket))
        center.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.socket))
    }

    func testAProblemIsKeptForTheSettingsUntilItIsGone() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: folder.socket))
        isOn = true
        let control = control()
        control.start()
        XCTAssertFalse(control.isListening)
        XCTAssertTrue(try XCTUnwrap(control.problem).contains("not a socket"))
        try FileManager.default.removeItem(atPath: folder.socket)
        control.reload()
        XCTAssertNil(control.problem)
        XCTAssertTrue(control.isListening)
    }

    func testTheSwitchesWriteTheirSettingsAndOpenTheSocket() {
        let saved = (Defaults.assistantControl.enabled, Defaults.assistantWindowTitles.enabled)
        defer { (Defaults.assistantControl.enabled, Defaults.assistantWindowTitles.enabled) = saved }
        (Defaults.assistantControl.enabled, Defaults.assistantWindowTitles.enabled) = (false, false)
        let control = AssistantControl(path: { [folder] in folder.socket }, center: center)
        let model = AssistantControlSettingsModel(control: control, center: center)
        model.allowsControl = true
        XCTAssertTrue(Defaults.assistantControl.enabled)
        XCTAssertTrue(control.isListening)
        model.includesTitles = true
        XCTAssertTrue(Defaults.assistantWindowTitles.enabled)

        Defaults.assistantWindowTitles.enabled = false
        Notification.Name.configImported.post(center: center)
        XCTAssertFalse(model.includesTitles, "changed elsewhere")
        model.allowsControl = false
        XCTAssertFalse(control.isListening)
    }
}
