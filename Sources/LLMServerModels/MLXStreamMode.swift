import Foundation

public enum MLXStreamMode: String, Codable, Sendable, Equatable, CaseIterable {
    case scopedNewStream = "scoped_new_stream"
    case reusedTaskLocalStream = "reused_task_local_stream"
    case threadDefaultStream = "thread_default_stream"
}
