import Foundation
import LLMServerModels
import os.log

public struct DetachedServerHandle: Sendable {
    public let config: ServerConfig
    private let stopClosure: @Sendable () async -> Void
    private let waitForTerminationClosure: @Sendable () async -> Void

    public init(
        config: ServerConfig,
        stop: @escaping @Sendable () async -> Void,
        waitForTermination: @escaping @Sendable () async -> Void = {}
    ) {
        self.config = config
        stopClosure = stop
        waitForTerminationClosure = waitForTermination
    }

    public func stop() async {
        await stopClosure()
    }

    public func waitForTermination() async {
        await waitForTerminationClosure()
    }
}

public enum DetachedServerController {
    public static func launchDetachedServer(
        config: ServerConfig,
        executablePath: String,
        environment: [String: String]
    ) async throws -> DetachedServerHandle {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ServerLaunchCommandBuilder.arguments(for: config)
        process.environment = environment
        configureLogging(for: process)

        let (terminationStream, terminationContinuation) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in
            terminationContinuation.finish()
        }

        try process.run()

        let host = config.localHost
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            guard process.isRunning else { break }
            if await isHealthy(host: host, port: config.port) {
                return DetachedServerHandle(
                    config: config,
                    stop: {
                        await stopProcess(process: process, host: host, port: config.port)
                    },
                    waitForTermination: {
                        for await _ in terminationStream {}
                    }
                )
            }
            try? await Task.sleep(for: .milliseconds(200))
        }

        if process.isRunning {
            process.terminate()
        }

        throw NSError(
            domain: "DetachedServerController",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for server to become healthy"]
        )
    }

    private static func configureLogging(for process: Process) {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".llmserverplus/server.log")
        let logDir = logURL.deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: logDir) {
            do {
                try FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
            } catch {
                os_log(
                    .error,
                    "DetachedServerController: failed to create log directory at %{public}@: %{public}@",
                    logDir,
                    error.localizedDescription
                )
            }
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
    }

    public static func stopRunningServer(host: String, port: Int) async {
        guard let url = URL(string: "http://\(host):\(port)/v1/shutdown") else { return }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: request)
    }

    public static func isHealthy(host: String, port: Int) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    private static func stopProcess(process: Process, host: String, port: Int) async {
        if await postShutdown(host: host, port: port) {
            var attempts = 0
            while attempts < 50, process.isRunning {
                try? await Task.sleep(for: .milliseconds(100))
                attempts += 1
            }
            if !process.isRunning { return }
        }

        if process.isRunning {
            process.terminate()
            var attempts = 0
            while attempts < 30, process.isRunning {
                try? await Task.sleep(for: .milliseconds(100))
                attempts += 1
            }
        }
    }

    private static func postShutdown(host: String, port: Int) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/v1/shutdown") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse).map { (200 ..< 300).contains($0.statusCode) } ?? false
        } catch {
            return false
        }
    }
}
