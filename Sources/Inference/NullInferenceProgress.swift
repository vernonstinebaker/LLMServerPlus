public struct NullInferenceProgress: InferenceProgress, Sendable {
    public init() {}
    public func prefillWillStart(tokenCount: Int) async {}
    public func prefillDidFinish() async {}
}
