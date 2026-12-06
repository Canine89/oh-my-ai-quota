import Foundation

struct QuotaBucket: Codable {
    let id: String
    let label: String
    let windowType: String   // "5h" | "weekly" | "monthly" | "credits" | "session"
    let remainingPercent: Double?
    let usedPercent: Double?
    let resetAt: String?
    let resetHuman: String?
    let detail: String?
    let isStale: Bool
}

struct ModelUsage: Codable {
    let model: String
    let inputTokens: Int64
    let outputTokens: Int64
    let cacheReadTokens: Int64
    let cacheWriteTokens: Int64
    let totalTokens: Int64
}

struct ExtraMetric: Codable {
    let label: String
    let value: String
}

struct DailyBurn: Codable {
    let date: String
    let label: String
    let totalTokens: Int64
    let claudeTokens: Int64
    let codexTokens: Int64
    let geminiTokens: Int64
    let inputTokens: Int64
    let outputTokens: Int64
    let cacheTokens: Int64
}

struct SessionItem: Codable {
    let id: String
    let agentId: String
    let agentName: String
    let title: String
    let model: String
    let timestamp: String
    let totalTokens: Int64
    let inputTokens: Int64
    let outputTokens: Int64
}

struct AgentStatus: Codable {
    let id: String
    let indexCode: String
    let name: String
    let vendor: String
    let installed: Bool
    let loggedIn: Bool
    let account: String?
    let plan: String?
    let cliVersion: String?
    let sourceKind: String   // "live_cli" | "session_telemetry" | "local_cache" | "local_db" | "cli_auth"
    let sourceLabel: String
    let sourcePath: String
    let lastUpdatedAt: String?
    let primaryRemainingPercent: Double?
    let primaryWindowLabel: String?
    let primaryResetAt: String?
    let buckets: [QuotaBucket]
    let tokens5h: Int64
    let tokens24h: Int64
    let tokens7d: Int64
    let inputTokens7d: Int64
    let outputTokens7d: Int64
    let cacheTokens7d: Int64
    let estimatedValueUsd7d: Double?
    let extraMetrics: [ExtraMetric]
    let models: [ModelUsage]
    let notes: String?
}

struct TelemetrySummary: Codable {
    let installedCount: Int
    let loggedInCount: Int
    let quotaTrackedCount: Int
    let lowestRemainingPercent: Double?
    let lowestRemainingAgent: String?
    let totalTokens7d: Int64
    let totalTokens24h: Int64
    let totalTokens5h: Int64
}

struct TelemetrySnapshot: Codable {
    let generatedAt: String
    let hostName: String
    let refreshDurationMs: Int
    let summary: TelemetrySummary
    let agents: [AgentStatus]
    let dailyBurn: [DailyBurn]
    let recentSessions: [SessionItem]
}
