export interface QuotaBucket {
  id: string;
  label: string;
  windowType: "5h" | "weekly" | "monthly" | "credits" | "session" | string;
  remainingPercent?: number | null;
  usedPercent?: number | null;
  resetAt?: string | null;
  resetHuman?: string | null;
  detail?: string | null;
  isStale: boolean;
}

export interface ModelUsage {
  model: string;
  inputTokens: number;
  outputTokens: number;
  cacheReadTokens: number;
  cacheWriteTokens: number;
  totalTokens: number;
}

export interface ExtraMetric {
  label: string;
  value: string;
}

export interface DailyBurn {
  date: string;
  label: string;
  totalTokens: number;
  claudeTokens: number;
  codexTokens: number;
  geminiTokens: number;
  inputTokens: number;
  outputTokens: number;
  cacheTokens: number;
}

export interface SessionItem {
  id: string;
  agentId: string;
  agentName: string;
  title: string;
  model: string;
  timestamp: string;
  totalTokens: number;
  inputTokens: number;
  outputTokens: number;
}

export interface AgentStatus {
  id: string;
  indexCode: string;
  name: string;
  vendor: string;
  installed: boolean;
  loggedIn: boolean;
  account?: string | null;
  plan?: string | null;
  cliVersion?: string | null;
  sourceKind: string;
  sourceLabel: string;
  sourcePath: string;
  lastUpdatedAt?: string | null;
  primaryRemainingPercent?: number | null;
  primaryWindowLabel?: string | null;
  primaryResetAt?: string | null;
  buckets: QuotaBucket[];
  tokens5h: number;
  tokens24h: number;
  tokens7d: number;
  inputTokens7d: number;
  outputTokens7d: number;
  cacheTokens7d: number;
  estimatedValueUsd7d?: number | null;
  extraMetrics: ExtraMetric[];
  models: ModelUsage[];
  notes?: string | null;
}

export interface TelemetrySummary {
  installedCount: number;
  loggedInCount: number;
  quotaTrackedCount: number;
  lowestRemainingPercent?: number | null;
  lowestRemainingAgent?: string | null;
  totalTokens7d: number;
  totalTokens24h: number;
  totalTokens5h: number;
}

export interface TelemetrySnapshot {
  generatedAt: string;
  hostName: string;
  refreshDurationMs: number;
  summary: TelemetrySummary;
  agents: AgentStatus[];
  dailyBurn: DailyBurn[];
  recentSessions: SessionItem[];
}

export interface UpdateStatus {
  currentVersion: string;
  latestVersion?: string | null;
  updateAvailable: boolean;
  state: "idle" | "checking" | "available" | "up_to_date" | "downloading" | "installing" | "error" | string;
  message?: string | null;
  releaseNotes?: string | null;
  releaseUrl?: string | null;
  downloadUrl?: string | null;
  checkedAt?: string | null;
}

export type ThemeMode = "paper" | "graphite";
export type ViewTab = "overview" | "ledger";

declare global {
  interface Window {
    webkit?: {
      messageHandlers?: {
        quota?: {
          postMessage: (msg: Record<string, unknown>) => void;
        };
      };
    };
    __QUOTA_RECEIVE__?: (snapshot: TelemetrySnapshot) => void;
    __QUOTA_LOADING__?: (loading: boolean) => void;
    __QUOTA_UPDATE__?: (status: UpdateStatus) => void;
  }
}
