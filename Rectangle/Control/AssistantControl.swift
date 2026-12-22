/// AssistantControl.swift

import Cocoa

/// Turns requests in the control protocol into calls of `WindowControl`.
///
/// A request is `{"version": 1, "tool": <name>, "arguments": {…}}`. The reply holds `version` and either
/// `result` or `error`, a `ControlError`. Keys are in snake case.
final class ControlRequestHandler {
    /// The version of the protocol. The helper `zectangle-mcp` has the same number, and each side refuses
    /// another: a helper that an assistant started before an upgrade outlives the app it came with.
    static let version = 1

    enum Tool: String, CaseIterable {
        case listScreens = "list_screens"
        case listWindows = "list_windows"
        case listPositions = "list_positions"
        case moveWindows = "move_windows"
        case undoLastMove = "undo_last_move"
        case setSnapMode = "set_snap_mode"
    }

    private struct Envelope: Decodable {
        let version: Int
        let tool: String?
    }
    private struct Arguments<Value: Decodable>: Decodable {
        let arguments: Value
    }
    private struct Moves: Decodable {
        let moves: [WindowControl.Move]
    }
    private struct Mode: Decodable {
        let snapMode: String
    }
    private struct Success<Value: Encodable>: Encodable {
        let version = ControlRequestHandler.version
        let result: Value
    }
    private struct Failure: Encodable {
        let version = ControlRequestHandler.version
        let error: ControlError
    }

    private let control: WindowControl

    init(control: WindowControl = WindowControl()) {
        self.control = control
    }

    /// Calls `reply` once with the reply to `request`.
    func handle(_ request: Data, reply: @escaping (Data) -> Void) {
        func answer<Value: Encodable>(_ result: Result<Value, ControlError>) {
            switch result {
            case .success(let value): reply(Self.encode(Success(result: value)))
            case .failure(let error): reply(Self.encode(error))
            }
        }
        do throws(ControlError) {
            let envelope = try Self.decode(Envelope.self, from: request)
            guard envelope.version == Self.version else {
                throw ControlError(code: "version_mismatch", message: "The assistant's helper speaks version \(envelope.version) of the protocol and Zectangle version \(Self.version). Restart the assistant, and Zectangle if that does not help.")
            }
            guard let name = envelope.tool, let tool = Tool(rawValue: name) else {
                throw ControlError(code: "unknown_tool", message: "There is no tool \"\(envelope.tool ?? "")\".")
            }
            switch tool {
            case .listScreens: answer(.success(control.listScreens()))
            case .listWindows: answer(control.listWindows())
            case .listPositions: answer(.success(control.listPositions()))
            case .moveWindows:
                control.moveWindows(try Self.decode(Arguments<Moves>.self, from: request).arguments.moves, reply: answer)
            case .undoLastMove: control.undoLastMove(reply: answer)
            case .setSnapMode:
                answer(control.setSnapMode(try Self.decode(Arguments<Mode>.self, from: request).arguments.snapMode))
            }
        } catch {
            reply(Self.encode(error))
        }
    }

    static func encode(_ error: ControlError) -> Data {
        encode(Failure(error: error))
    }

    private static func encode<Value: Encodable>(_ value: Value) -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        // A frame that is infinite cannot be written as a JSON number.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        do {
            return try encoder.encode(value)
        } catch {
            return Data(#"{"version":\#(version),"error":{"code":"internal","message":"The reply could not be written."}}"#.utf8)
        }
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws(ControlError) -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch DecodingError.keyNotFound(let key, let context) {
            throw .invalidArguments("\(place(context.codingPath + [key])) is missing.")
        } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context) {
            throw .invalidArguments("\(place(context.codingPath)) has the wrong type.")
        } catch DecodingError.dataCorrupted(let context) where !context.codingPath.isEmpty {
            throw .invalidArguments("\(place(context.codingPath)) has a value that is not allowed.")
        } catch {
            throw .invalidArguments("The request is not JSON.")
        }
    }

    /// `arguments.moves[1].window_id`, for a coding path.
    private static func place(_ path: [CodingKey]) -> String {
        guard !path.isEmpty else { return "The request" }
        return path.reduce(into: "") { text, key in
            if let index = key.intValue {
                text += "[\(index)]"
            } else {
                let name = key.stringValue.reduce(into: "") { $0 += $1.isUppercase ? "_" + $1.lowercased() : String($1) }
                text += text.isEmpty ? name : "." + name
            }
        }
    }
}

/// Listens for AI assistants while the setting is on.
@Observable
final class AssistantControl {
    static let shared = AssistantControl()

    /// Why nothing is listening although the setting is on.
    private(set) var problem: String?

    @ObservationIgnored private let isOn: () -> Bool
    @ObservationIgnored private let path: () throws -> String
    @ObservationIgnored private let handler: ControlRequestHandler
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var server: ControlServer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(isOn: @escaping () -> Bool = AssistantControl.isAllowed,
         path: @escaping () throws -> String = AssistantControl.standardPath,
         handler: ControlRequestHandler = ControlRequestHandler(), center: NotificationCenter = .default) {
        self.isOn = isOn
        self.path = path
        self.handler = handler
        self.center = center
    }

    deinit { observers.forEach(center.removeObserver) }

    /// Whether the user lets assistants control windows.
    static func isAllowed() -> Bool {
        Defaults.assistantControl.enabled
    }

    /// `control.sock` in the app's folder in Application Support. The helper `zectangle-mcp` looks there too.
    static func standardPath() throws -> String {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.knollsoft.Rectangle", isDirectory: true)
            .appendingPathComponent("control.sock").path
    }

    var isListening: Bool { server?.isRunning == true }

    /// Listens if the setting says so, and follows it from here on. Called once at launch.
    func start() {
        observers = [
            Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.reload() },
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                self?.close()
            },
        ]
        reload()
    }

    /// Opens or closes the socket as the setting says; changes nothing when it is as it should be.
    func reload() {
        guard isOn() else { return close() }
        guard !isListening else { return }
        do {
            let server = ControlServer(path: try path(), refusal: ControlRequestHandler.encode) { [handler] in handler.handle($0, reply: $1) }
            try server.start()
            self.server = server
            problem = nil
        } catch {
            problem = (error as? ControlServerError)?.description ?? error.localizedDescription
            Logger.log("Assistants cannot connect: \(problem ?? "")")
        }
    }

    private func close() {
        server?.stop()
        server = nil
        problem = nil
    }
}
