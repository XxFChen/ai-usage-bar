import Foundation

public struct UsageService: Sendable {
    private let providers: [AIProviderID: any UsageProviderClient]

    public init(
        chatgpt: any UsageProviderClient = ChatGPTUsageProvider(),
        claude: any UsageProviderClient = ClaudeUsageProvider(),
        gemini: any UsageProviderClient = GeminiUsageProvider()
    ) {
        self.providers = [
            .chatgpt: chatgpt,
            .claude: claude,
            .gemini: gemini
        ]
    }

    public func fetchAll(preferences: AppPreferences, now: Date = Date()) async -> [AIProviderID: ProviderUsageSnapshot] {
        if preferences.useDemoData {
            return DemoUsageGenerator.snapshots(now: now)
        }

        return await withTaskGroup(of: (AIProviderID, ProviderUsageSnapshot).self) { group in
            for id in AIProviderID.allCases {
                let config = preferences.configuration(for: id)
                let client = providers[id]
                group.addTask {
                    guard config.authMode != .disabled, let client else {
                        return (id, ProviderUsageSnapshot(provider: id, state: .unconfigured))
                    }
                    do {
                        let snapshot = try await client.fetchUsage(config: config, now: now)
                        return (id, snapshot)
                    } catch let err as ProviderFetchError {
                        if case .disabled = err {
                            return (id, ProviderUsageSnapshot(provider: id, state: .unconfigured))
                        }
                        return (id, ProviderUsageSnapshot(
                            provider: id,
                            state: .error(err.localizedDescription),
                            lastUpdated: now
                        ))
                    } catch {
                        return (id, ProviderUsageSnapshot(
                            provider: id,
                            state: .error(error.localizedDescription),
                            lastUpdated: now
                        ))
                    }
                }
            }

            var results: [AIProviderID: ProviderUsageSnapshot] = [:]
            for await (id, snapshot) in group {
                results[id] = snapshot
            }
            return results
        }
    }
}
