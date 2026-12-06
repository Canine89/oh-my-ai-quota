import React from "react";
import { TelemetrySnapshot } from "../types";
import {
  formatExact,
  formatPercent,
  formatRelativeTime,
  formatTokens,
} from "../utils/format";

interface Props {
  snapshot: TelemetrySnapshot;
  onSelectAgent: (agentId: string) => void;
}

export const AgentLedger: React.FC<Props> = ({ snapshot, onSelectAgent }) => {
  return (
    <div className="ledger-view">
      {/* Section 1: Telemetry Source Matrix */}
      <section>
        <div className="ledger-head">
          <div>
            <span className="micro-label">SYSTEM INVENTORY // 01</span>
            <h2 className="ledger-title">Installed Agent Provenance</h2>
          </div>
          <span className="micro-label">
            HOST: {snapshot.hostName.toUpperCase()} · {snapshot.refreshDurationMs}MS
          </span>
        </div>

        <table className="swiss-table">
          <thead>
            <tr>
              <th>INDEX</th>
              <th>AGENT</th>
              <th>ACCOUNT / PLAN</th>
              <th>SOURCE</th>
              <th className="num">REMAINING</th>
              <th className="num">7D TOKENS</th>
              <th className="num">LAST ACTIVITY</th>
            </tr>
          </thead>
          <tbody>
            {snapshot.agents.map((ag) => (
              <tr
                key={ag.id}
                style={{ cursor: "pointer" }}
                onClick={() => onSelectAgent(ag.id)}
              >
                <td className="font-mono" style={{ color: "var(--ink-muted)", fontSize: "11px" }}>
                  {ag.indexCode}
                </td>
                <td style={{ fontWeight: 600 }}>{ag.name}</td>
                <td className="font-mono" style={{ fontSize: "11px", color: "var(--ink-secondary)" }}>
                  {ag.account || "—"} {ag.plan ? `· ${ag.plan}` : ""}
                </td>
                <td className="font-mono" style={{ fontSize: "10.5px", color: "var(--ink-muted)" }}>
                  {ag.sourcePath}
                </td>
                <td className="num">
                  {ag.primaryRemainingPercent != null
                    ? formatPercent(ag.primaryRemainingPercent)
                    : "—"}
                </td>
                <td className="num">
                  {ag.tokens7d > 0 ? formatTokens(ag.tokens7d) : "—"}
                </td>
                <td className="num" style={{ color: "var(--ink-secondary)" }}>
                  {formatRelativeTime(ag.lastUpdatedAt)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {/* Section 2: Recent Local Sessions */}
      <section>
        <div className="ledger-head">
          <div>
            <span className="micro-label">ACTIVITY LEDGER // 02</span>
            <h2 className="ledger-title">Recent Local Sessions</h2>
          </div>
          <span className="micro-label">
            LATEST {snapshot.recentSessions.length} RECORDS
          </span>
        </div>

        <table className="swiss-table">
          <thead>
            <tr>
              <th>TIME</th>
              <th>AGENT</th>
              <th>WORKSPACE / TITLE</th>
              <th>MODEL</th>
              <th className="num">INPUT</th>
              <th className="num">OUTPUT</th>
              <th className="num">TOTAL TOKENS</th>
            </tr>
          </thead>
          <tbody>
            {snapshot.recentSessions.map((s) => (
              <tr key={`${s.agentId}-${s.id}`}>
                <td className="font-mono" style={{ fontSize: "11px", color: "var(--ink-secondary)" }}>
                  {formatRelativeTime(s.timestamp)}
                </td>
                <td style={{ fontWeight: 500 }}>{s.agentName}</td>
                <td
                  style={{
                    maxWidth: "280px",
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                  }}
                >
                  {s.title}
                </td>
                <td className="font-mono" style={{ fontSize: "11px", color: "var(--ink-secondary)" }}>
                  {s.model}
                </td>
                <td className="num" style={{ color: "var(--ink-secondary)" }}>
                  {s.inputTokens > 0 ? formatExact(s.inputTokens) : "—"}
                </td>
                <td className="num" style={{ color: "var(--ink-secondary)" }}>
                  {s.outputTokens > 0 ? formatExact(s.outputTokens) : "—"}
                </td>
                <td className="num" style={{ fontWeight: 500 }}>
                  {s.totalTokens > 0 ? formatTokens(s.totalTokens) : "—"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    </div>
  );
};
