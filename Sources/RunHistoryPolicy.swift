import Foundation

/// How much of each dictation the Run Log keeps on disk.
enum RunHistoryPolicy: String, CaseIterable, Identifiable {
    case off
    case textOnly
    case everything

    static let storageKey = "run_history_policy"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Nothing"
        case .textOnly: return "Text only"
        case .everything: return "Everything, for debugging"
        }
    }

    var explanation: String {
        switch self {
        case .off:
            return "New dictations are not saved. A failed dictation can't be retried."
        case .textOnly:
            return "Saves what you said and the result. Audio and any text being edited are kept only when a dictation fails, so you can retry it."
        case .everything:
            return "Also saves audio, screenshots, selected text, window titles and prompts, unencrypted, on this Mac."
        }
    }

    static func load(from defaults: UserDefaults) -> RunHistoryPolicy {
        defaults.string(forKey: storageKey).flatMap(RunHistoryPolicy.init) ?? .textOnly
    }

    func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }

    /// The part of a run this policy lets reach disk, or nil to save nothing. The caller
    /// deletes the recording when the returned item no longer refers to it.
    func itemToStore(_ item: PipelineHistoryItem) -> PipelineHistoryItem? {
        switch self {
        case .off: return nil
        case .everything: return item
        case .textOnly:
            let failed = item.postProcessingStatus.hasPrefix("Error:")
            return PipelineHistoryItem(
                intent: item.intent,
                selectedText: failed ? item.selectedText : nil,
                id: item.id,
                timestamp: item.timestamp,
                rawTranscript: item.rawTranscript,
                postProcessedTranscript: item.postProcessedTranscript,
                postProcessingPrompt: nil,
                contextSummary: "",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "Not saved",
                postProcessingStatus: item.postProcessingStatus,
                debugStatus: item.debugStatus,
                customVocabulary: "",
                audioFileName: failed ? item.audioFileName : nil
            )
        }
    }
}
