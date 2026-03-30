import Logging
import OSLog

let logger = Logger(label: "ai.llmserverplus.inference")

let oslog = os.Logger(subsystem: "ai.llmserverplus", category: "inference")

let signposter = OSSignposter(subsystem: "ai.llmserverplus", category: "inference")
