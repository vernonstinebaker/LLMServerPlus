import AppKit
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI

@MainActor
final class MenuBarController {
    let viewModel: MenuBarViewModel

    init() {
        self.viewModel = MenuBarViewModel(
            launchServer: { config in
                guard let executableURL = Bundle.main.executableURL else {
                    throw MenuBarControllerError.missingExecutable
                }

                let process = Process()
                process.executableURL = executableURL
                process.arguments = ServerLaunchCommandBuilder.arguments(for: config)
                process.standardInput = Pipe()

                let logHandle = try MenuBarController.makeLogHandle()
                process.standardOutput = logHandle
                process.standardError = logHandle
                try process.run()
            },
            stopServerAction: {
                ApplicationRuntime.stopServer()
            },
            openPath: { path in
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            },
            revealPath: { path in
                let targetURL = URL(fileURLWithPath: path)
                let directoryURL = targetURL.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directoryURL.path) {
                    try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                }
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([targetURL])
                } else {
                    NSWorkspace.shared.open(directoryURL)
                }
            },
            quitAction: {
                NSApplication.shared.terminate(nil)
            }
        )
    }

    nonisolated private static func makeLogHandle() throws -> FileHandle {
        let directoryURL = URL(fileURLWithPath: ServerConfig.configDirectory)
        if !FileManager.default.fileExists(atPath: directoryURL.path) {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        let logURL = directoryURL.appendingPathComponent("server.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }

        let handle = try FileHandle(forWritingTo: logURL)
        try handle.seekToEnd()
        return handle
    }
}

private enum MenuBarControllerError: LocalizedError {
    case missingExecutable

    var errorDescription: String? {
        switch self {
        case .missingExecutable:
            return "Could not locate the llmserverplus executable."
        }
    }
}
