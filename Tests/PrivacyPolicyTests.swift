import Foundation

enum PrivacyPolicyTests {
    static func run() async {
        await testProviderURLs()
        testRunHistory()
        testUpdateRequirement()
    }

    private static func testProviderURLs() async {
        for allowed in ["https://api.example.invalid/v1", "http://localhost:11434/v1", "http://127.0.0.1:1234/v1",
                        "http://[::1]:1234/v1", "wss://api.example.invalid", "ws://localhost:1"] {
            TestSupport.expect(ProviderURLPolicy.allows(URL(string: allowed)), "\(allowed) should be allowed")
        }
        for blocked in ["http://api.example.invalid/v1", "http://192.168.1.4/v1", "ws://api.example.invalid",
                        "http://localhost.example.invalid", "file:///tmp/x", ""] {
            TestSupport.expect(!ProviderURLPolicy.allows(URL(string: blocked)), "\(blocked) should be blocked")
        }

        // Every provider request passes this check before a connection is opened.
        let request = URLRequest(url: URL(string: "http://api.example.invalid/v1/chat/completions")!)
        do {
            _ = try await LLMAPITransport.data(for: request)
            TestSupport.expect(false, "Insecure request must not be sent")
        } catch {
            TestSupport.expect(error is InsecureProviderURLError, "Insecure request must fail before connecting")
        }
        TestSupport.expect(
            RealtimeTranscriptionService.deriveWebSocketURL(baseURL: "http://api.example.invalid/v1", model: "m", language: nil) == nil,
            "Realtime audio must not use an unencrypted socket"
        )
    }

    private static func testRunHistory() {
        let suite = "NotypeTests.RunHistory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        TestSupport.expectEqual(RunHistoryPolicy.load(from: defaults), .textOnly)
        RunHistoryPolicy.off.save(to: defaults)
        TestSupport.expectEqual(RunHistoryPolicy.load(from: defaults), .off)

        func item(status: String) -> PipelineHistoryItem {
            PipelineHistoryItem(
                intent: .commandManual, selectedText: "selection", capturedSelection: "selection",
                timestamp: Date(), rawTranscript: "raw", postProcessedTranscript: "clean",
                postProcessingPrompt: "prompt", systemPrompt: "system", contextSummary: "summary",
                contextPrompt: "context", contextScreenshotDataURL: "image", contextScreenshotStatus: "available",
                postProcessingStatus: status, debugStatus: "Done", customVocabulary: "names",
                audioFileName: "a.wav", contextAppName: "App", contextWindowTitle: "Window"
            )
        }
        TestSupport.expect(RunHistoryPolicy.off.itemToStore(item(status: "ok")) == nil, "Off must store nothing")
        TestSupport.expectEqual(RunHistoryPolicy.everything.itemToStore(item(status: "ok"))?.contextScreenshotDataURL, "image")

        let text = RunHistoryPolicy.textOnly.itemToStore(item(status: "Post-processing succeeded"))!
        TestSupport.expectEqual([text.rawTranscript, text.postProcessedTranscript], ["raw", "clean"])
        TestSupport.expect(
            [text.selectedText, text.capturedSelection, text.postProcessingPrompt, text.systemPrompt, text.contextPrompt,
             text.contextScreenshotDataURL, text.audioFileName, text.contextAppName, text.contextWindowTitle]
                .allSatisfy { $0 == nil } && text.contextSummary.isEmpty && text.customVocabulary.isEmpty,
            "Text-only history must drop audio, screenshots and context"
        )
        let failed = RunHistoryPolicy.textOnly.itemToStore(item(status: "Error: offline"))!
        TestSupport.expectEqual([failed.audioFileName, failed.selectedText], ["a.wav", "selection"])
        TestSupport.expect(failed.contextScreenshotDataURL == nil, "Failed runs must not keep screenshots")
    }

    private static func testUpdateRequirement() {
        let requirement = UpdateSignature.requirement(bundleIdentifier: "so.notype", team: "ABCDE12345")
        TestSupport.expect(requirement?.contains("identifier \"so.notype\"") == true, "Requirement must pin the app")
        TestSupport.expect(requirement?.contains("leaf[subject.OU] = \"ABCDE12345\"") == true, "Requirement must pin the team")
        TestSupport.expect(UpdateSignature.requirement(bundleIdentifier: "so.notype", team: "") == nil, "A team is required")
        TestSupport.expect(
            UpdateSignature.requirement(bundleIdentifier: "x\" or true", team: "ABCDE12345") == nil,
            "Unexpected characters must not reach the requirement"
        )
        let unsigned = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
        do {
            try UpdateSignature.verify(appAt: unsigned, requirement: requirement ?? "")
            TestSupport.expect(false, "A missing app must not verify")
        } catch {}
    }
}
