import React, { useState } from "react";
import { AgentStatus } from "../types";
import {
  formatPercent,
  formatRelativeTime,
  formatResetAbsolute,
  formatTokens,
} from "../utils/format";
import { SegmentedGauge } from "./SegmentedGauge";

interface Props {
  agent: AgentStatus;
  onCopyPath: (path: string) => void;
}

export const AgentInspector: React.FC<Props> = ({ agent, onCopyPath }) => {
  const [copied, setCopied] = useState(false);

  const handleCopy = () => {
    onCopyPath(agent.sourcePath);
    setCopied(true);
    setTimeout(() => setCopied(false), 1400);
  };

  const totalComp = Math.max(
    1,
    agent.inputTokens7d + agent.outputTokens7d + agent.cacheTokens7d
  );
  const inPct = (agent.inputTokens7d / totalComp) * 100;
  const outPct = (agent.outputTokens7d / totalComp) * 100;
  const cachePct = (agent.cacheTokens7d / totalComp) * 100;
  const maxModelTok = Math.max(1, ...agent.models.map((m) => m.totalTokens));

  return (
    <aside className="inspector-col">
      {/* Specification Header */}
      <div className="inspector-head">
        <div className="inspector-meta-top">
          <span className="micro-label">{agent.indexCode} // INSPECTOR</span>
          <span
            className={`source-tag${agent.sourceKind === "live_cli" ? " live" : ""}`}
          >
            {agent.sourceLabel}
          </span>
        </div>

        <div className="inspector-title-row">
          <h2 className="inspector-title">{agent.name}</h2>
          <span className="inspector-vendor">{agent.vendor}</span>
        </div>

        <div className="inspector-account-strip">
          <span>
            <span className={`auth-dot${agent.loggedIn ? "" : " off"}`} />
            {agent.loggedIn ? agent.account || "로그인됨" : "미로그인"}
          </span>
          {agent.plan && <span className="agent-plan-tag">{agent.plan}</span>}
          {agent.cliVersion && (
            <span style={{ color: "var(--ink-muted)" }}>{agent.cliVersion}</span>
          )}
        </div>
      </div>

      {/* Quota Buckets */}
      {agent.buckets.length > 0 && (
        <div className="inspector-block">
          <div className="inspector-block-title">
            <span className="micro-label">QUOTA WINDOWS</span>
            <span className="micro-label">
              {agent.lastUpdatedAt ? `SYNC ${formatRelativeTime(agent.lastUpdatedAt)}` : ""}
            </span>
          </div>

          <div className="bucket-stack">
            {agent.buckets.map((b) => (
              <div key={b.id} className="bucket-item">
                <div className="bucket-top">
                  <span className="bucket-name">{b.label}</span>
                  <span className="bucket-pct">
                    {formatPercent(b.remainingPercent)}
                  </span>
                </div>

                <SegmentedGauge
                  percent={b.remainingPercent}
                  segments={30}
                  height={11}
                  isStale={b.isStale}
                />

                <div className="bucket-sub">
                  <span>
                    사용 {formatPercent(b.usedPercent)}
                    {b.isStale ? " · 캐시 스냅샷" : ""}
                  </span>
                  <span>
                    {b.resetHuman ? `리셋 ${b.resetHuman}` : ""}
                    {b.resetAt ? ` (${formatResetAbsolute(b.resetAt)})` : ""}
                  </span>
                </div>

                {b.detail && <div className="bucket-detail">{b.detail}</div>}
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Token Burn Triad (when local token logs exist) */}
      {(agent.tokens7d > 0 || agent.tokens24h > 0 || agent.tokens5h > 0) && (
        <div className="inspector-block">
          <div className="inspector-block-title">
            <span className="micro-label">LOCAL TOKEN CONSUMPTION</span>
            {agent.estimatedValueUsd7d != null && (
              <span className="micro-label" style={{ color: "var(--ink)" }}>
                ≈ ${agent.estimatedValueUsd7d.toFixed(1)} API EQ.
              </span>
            )}
          </div>

          <div className="triad-grid">
            <div className="triad-cell">
              <span className="micro-label">5 HOURS</span>
              <span className="triad-val">{formatTokens(agent.tokens5h)}</span>
            </div>
            <div className="triad-cell">
              <span className="micro-label">24 HOURS</span>
              <span className="triad-val">{formatTokens(agent.tokens24h)}</span>
            </div>
            <div className="triad-cell">
              <span className="micro-label">7 DAYS</span>
              <span className="triad-val">{formatTokens(agent.tokens7d)}</span>
            </div>
          </div>

          <div className="composition-bar" title="Input / Output / Cache 비율">
            <div
              style={{
                width: `${Math.max(1, inPct)}%`,
                background: "var(--ink)",
              }}
            />
            <div
              style={{
                width: `${Math.max(1, outPct)}%`,
                background: "var(--signal-vermilion)",
              }}
            />
            <div
              style={{
                width: `${cachePct}%`,
                background: "var(--rule-strong)",
              }}
            />
          </div>
          <div className="comp-legend">
            <span>IN {formatTokens(agent.inputTokens7d)}</span>
            <span style={{ color: "var(--signal-vermilion)" }}>
              OUT {formatTokens(agent.outputTokens7d)}
            </span>
            <span>CACHE {formatTokens(agent.cacheTokens7d)}</span>
          </div>
        </div>
      )}

      {/* Extra Spec Metrics */}
      {agent.extraMetrics.length > 0 && (
        <div className="inspector-block">
          <div className="inspector-block-title">
            <span className="micro-label">DIAGNOSTIC METRICS</span>
          </div>
          <div className="extra-grid">
            {agent.extraMetrics.map((m, i) => (
              <div key={i} className="extra-cell">
                <span className="extra-label">{m.label}</span>
                <span className="extra-val">{m.value}</span>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Per-Model Breakdown */}
      {agent.models.length > 0 && (
        <div className="inspector-block">
          <div className="inspector-block-title">
            <span className="micro-label">MODEL DISTRIBUTION (7D)</span>
            <span className="micro-label">{agent.models.length} MODELS</span>
          </div>
          <div className="model-list">
            {agent.models.slice(0, 6).map((m) => (
              <div key={m.model} className="model-row">
                <div className="model-row-top">
                  <span className="model-name">{m.model}</span>
                  <span className="model-tok">{formatTokens(m.totalTokens)}</span>
                </div>
                <div className="model-bar-bg">
                  <div
                    className="model-bar-fill"
                    style={{
                      width: `${Math.max(2, (m.totalTokens / maxModelTok) * 100)}%`,
                    }}
                  />
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Data Provenance */}
      <div className="provenance-box">
        <span className="micro-label">TELEMETRY SOURCE</span>
        {agent.notes && <p className="provenance-note">{agent.notes}</p>}
        <div className="path-line">
          <span
            style={{
              overflow: "hidden",
              textOverflow: "ellipsis",
              whiteSpace: "nowrap",
            }}
          >
            {agent.sourcePath}
          </span>
          <button type="button" className="copy-mini" onClick={handleCopy}>
            {copied ? "COPIED" : "COPY"}
          </button>
        </div>
      </div>
    </aside>
  );
};
