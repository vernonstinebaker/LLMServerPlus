import Darwin
import Foundation
import LLMServerModels
import os

public struct DetachedServerHandle: Sendable {
    private let stopClosure: @Sendable () async -> Void
    private let waitForTerminationClosure: @Sendable () async -> Void
    private let terminationStatusClosure: @Sendable () -> Int32?

    public init(
        stop: @escaping @Sendable () async -> Void,
        waitForTermination: @escaping @Sendable () async -> Void = {},
        terminationStatus: @escaping @Sendable () -> Int32? = { nil }
    ) {
        stopClosure = stop
        waitForTerminationClosure = waitForTermination
        terminationStatusClosure = terminationStatus
    }

    public func stop() async {
        await stopClosure()
    }

    public func waitForTermination() async {
        await waitForTerminationClosure()
    }

    public var terminationStatus: Int32? {
        terminationStatusClosure()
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
        let statusBox = OSAllocatedUnfairLock(initialState: Int32?.none)
        process.terminationHandler = { proc in
            statusBox.withLock { $0 = proc.terminationStatus }
            terminationContinuation.finish()
        }

        try process.run()

        do {
            return try await waitForHealthyHandle(
                process: process,
                config: config,
                terminationStream: terminationStream,
                statusBox: statusBox
            )
        } catch {
            await terminateAndWait(process: process)
            throw error
        }
    }

    private static func waitForHealthyHandle(
        process: Process,
        config: ServerConfig,
        terminationStream: AsyncStream<Void>,
        statusBox: OSAllocatedUnfairLock<Int32?>
    ) async throws -> DetachedServerHandle {
        let host = config.localHost
        let port = config.port
        let authToken = config.authToken
        return try await withTaskCancellationHandler {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                try Task.checkCancellation()
                guard process.isRunning else { break }
                if await isHealthy(host: host, port: port) {
                    return DetachedServerHandle(
                        stop: {
                            await stopProcess(
                                process: process,
                                host: host,
                                port: port,
                                authToken: authToken
                            )
                        },
                        waitForTermination: {
                            for await _ in terminationStream {}
                        },
                        terminationStatus: {
                            statusBox.withLock { $0 }
                        }
                    )
                }
                try await Task.sleep(for: .milliseconds(200))
            }

            throw NSError(
                domain: "DetachedServerController",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for server to become healthy"]
            )
        } onCancel: {
            process.terminate()
        }
    }

    static func prepareLogFile(at logURL: URL) {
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
        ServerLogStore.rotateIfNeeded(logURL: logURL)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(
                atPath: logURL.path,
                contents: nil,
                attributes: [.posixPermissions: 0o600]
            )
        }
    }

    private static func configureLogging(for process: Process) {
        let logURL = ServerLogStore.defaultLogURL
        prepareLogFile(at: logURL)
        if let logHandle = FileHandle(forWritingAtPath: logURL.path) {
            logHandle.seekToEndOfFile()
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
    }

    public static func isHealthy(host: String, port: Int) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    public static func requestShutdown(config: ServerConfig) async -> Bool {
        await postShutdown(host: config.localHost, port: config.port, authToken: config.authToken)
    }

    public static func shutdownRequest(host: String, port: Int, authToken: String?) -> URLRequest? {
        guard let url = URL(string: "http://\(host):\(port)/v1/shutdown") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        if let authToken, !authToken.isEmpty {
            request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func stopProcess(process: Process, host: String, port: Int, authToken: String?) async {
        if await postShutdown(host: host, port: port, authToken: authToken) {
            await waitForExit(process: process, maxAttempts: 50)
            if !process.isRunning {
                return
            }
        }

        await terminateAndWait(process: process)
    }

    private static func postShutdown(host: String, port: Int, authToken: String?) async -> Bool {
        guard let request = shutdownRequest(host: host, port: port, authToken: authToken) else { return false }
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse).map { (200 ..< 300).contains($0.statusCode) } ?? false
        } catch {
            return false
        }
    }

    static func terminateAndWait(process: Process, graceAttempts: Int = 30) async {
        if process.isRunning {
            process.terminate()
            await waitForExit(process: process, maxAttempts: graceAttempts)
        }
        if process.isRunning {
            let pid = process.processIdentifier
            if pid > 0 {
                kill(pid, SIGKILL)
                await waitForExit(process: process, maxAttempts: 20)
            }
        }
    }

    private static func waitForExit(process: Process, maxAttempts: Int) async {
        var attempts = 0
        while attempts < maxAttempts, process.isRunning {
            try? await Task.sleep(for: .milliseconds(100))
            attempts += 1
        }
    }
}
