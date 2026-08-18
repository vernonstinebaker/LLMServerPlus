import Foundation

public enum DiskCacheConfigurationError: Error, Equatable, Sendable {
    case pathOutsideAllowedRoot(String)
}

public enum DiskCacheDirectoryValidator {
    public static func isContained(path: String, withinRoot root: String) -> Bool {
        let expandedRoot = (root as NSString).expandingTildeInPath
        let expandedPath = (path as NSString).expandingTildeInPath
        let rootURL = URL(fileURLWithPath: expandedRoot, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let candidateURL = URL(fileURLWithPath: expandedPath, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let rootPath = rootURL.path
        let candidatePath = candidateURL.path
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    public static func validatedURL(
        path: String,
        withinRoot root: String = ServerConfig.configDirectory
    ) throws -> URL {
        let expandedPath = (path as NSString).expandingTildeInPath
        guard isContained(path: expandedPath, withinRoot: root) else {
            throw DiskCacheConfigurationError.pathOutsideAllowedRoot(expandedPath)
        }
        return URL(fileURLWithPath: expandedPath, isDirectory: true)
    }
}
