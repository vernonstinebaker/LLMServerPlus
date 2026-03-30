import Darwin
import Foundation
import LLMServerModels

public struct DetachedServerHandle: Sendable {
    public let config: ServerConfig
    public let processIdentifier: Int32
    private let stopClosure: @Sendable () async -> Void

    public init(config: ServerConfig, processIdentifier: Int32, stop: @escaping @Sendable () async -> Void) {
        self.config = config
        self.processIdentifier = processIdentifier
        self.stopClosure = stop
    }

    public func stop() async {
        await stopClosure()
    }
}

public enum DetachedServerController {
    public static func isRunning() -> Bool {
        guard case .success(let state) = ServerProcessState.load() else {
            return false
        }
        return ServerProcessState.isProcessRunning(state.pid)
    }

    public static func attachToRunningServer(config: ServerConfig) -> DetachedServerHandle? {
        guard case .success(let state) = ServerProcessState.load(),
              ServerProcessState.isProcessRunning(state.pid) else {
            return nil
        }

        return DetachedServerHandle(
            config: config.with(port: state.port),
            processIdentifier: state.pid,
            stop: {
                await stopProcess(pid: state.pid)
            }
        )
    }

    public static func stopRunningServer() async {
        guard case .success(let state) = ServerProcessState.load() else { return }
        await stopProcess(pid: state.pid)
    }

    public static func launchDetachedServer(config: ServerConfig, executablePath: String, environment: [String: String]) async throws -> DetachedServerHandle {
        if let existing = attachToRunningServer(config: config) {
            return existing
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ServerLaunchCommandBuilder.arguments(for: config)
        process.environment = environment

        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".llmserverplus/server.log")
        let logDir = logURL.deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: logDir) {
            try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
        }
        FileManager.default.createFile(atPath: logURL.path, contents: nil, attributes: nil)
        if let logHandle = FileHandle(forWritingAtPath: logURL.path) {
            logHandle.seekToEndOfFile()
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        try process.run()

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if process.isRunning,
               case .success(let state) = ServerProcessState.load(),
               state.pid == process.processIdentifier,
               ServerProcessState.isProcessRunning(state.pid) {
                return DetachedServerHandle(
                    config: config.with(port: state.port),
                    processIdentifier: process.processIdentifier,
                    stop: {
                        if process.isRunning {
                            process.terminate()
                        }
                        await stopRunningServer()
                    }
                )
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        if process.isRunning {
            process.terminate()
        }

        throw NSError(
            domain: "DetachedServerController",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for detached server process to start"]
        )
    }

    private static func stopProcess(pid: Int32) async {
        guard ServerProcessState.isProcessRunning(pid) else {
            try? ServerProcessState.removeIfOwnedByProcess(pid)
            return
        }

        if case .success(let state) = ServerProcessState.load(), state.pid == pid {
            let host = state.host == "0.0.0.0" ? "127.0.0.1" : state.host
            if await postShutdown(host: host, port: state.port) {
                var attempts = 0
                while attempts < 50, ServerProcessState.isProcessRunning(pid) {
                    try? await Task.sleep(for: .milliseconds(100))
                    attempts += 1
                }
                if !ServerProcessState.isProcessRunning(pid) {
                    try? ServerProcessState.removeIfOwnedByProcess(pid)
                    return
                }
            }
        }

        if kill(pid, SIGTERM) == 0 {
            var attempts = 0
            while attempts < 50, ServerProcessState.isProcessRunning(pid) {
                try? await Task.sleep(for: .milliseconds(100))
                attempts += 1
            }
        }

        if !ServerProcessState.isProcessRunning(pid) {
            try? ServerProcessState.removeIfOwnedByProcess(pid)
        }
    }

    private static func postShutdown(host: String, port: Int) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/v1/shutdown") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        } catch {
            return false
        }
    }
}
