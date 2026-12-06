import React, { useState } from "react";
import { DailyBurn } from "../types";
import { formatTokens } from "../utils/format";

interface Props {
  dailyBurn: DailyBurn[];
}

export const BurnChronogram: React.FC<Props> = ({ dailyBurn }) => {
  const [hoverIdx, setHoverIdx] = useState<number | null>(null);

  const maxTotal = Math.max(1, ...dailyBurn.map((d) => d.totalTokens));
  const activeIdx = hoverIdx !== null ? hoverIdx : dailyBurn.length - 1;
  const activeDay = dailyBurn[activeIdx];

  const chartH = 112;
  const chartW = 620;
  const padL = 44;
  const padR = 12;
  const padT = 10;
  const padB = 24;
  const innerW = chartW - padL - padR;
  const innerH = chartH - padT - padB;
  const colW = innerW / Math.max(1, dailyBurn.length);
  const barW = Math.min(44, colW * 0.56);

  const yTicks = [0, 0.5, 1];

  return (
    <section className="chronogram-section">
      <div className="chrono-header">
        <span className="micro-label">07D TOKEN BURN CHRONOGRAM // LOCAL LOGS</span>
        <div className="chrono-legend">
          <span className="legend-item">
            <span className="legend-swatch" style={{ background: "var(--bar-claude)" }} />
            CLAUDE
          </span>
          <span className="legend-item">
            <span className="legend-swatch" style={{ background: "var(--bar-codex)" }} />
            CODEX
          </span>
          <span className="legend-item">
            <span className="legend-swatch" style={{ background: "var(--bar-gemini)" }} />
            GEMINI
          </span>
        </div>
      </div>

      <div className="chrono-chart-box">
        <svg
          viewBox={`0 0 ${chartW} ${chartH}`}
          width="100%"
          height={chartH}
          style={{ display: "block", overflow: "visible" }}
          onMouseLeave={() => setHoverIdx(null)}
        >
          {/* Horizontal technical grid hairlines */}
          {yTicks.map((t, idx) => {
            const y = padT + innerH * (1 - t);
            const val = Math.round(maxTotal * t);
            return (
              <g key={idx}>
                <line
                  x1={padL}
                  y1={y}
                  x2={chartW - padR}
                  y2={y}
                  stroke="var(--rule)"
                  strokeWidth="1"
                  strokeDasharray={t === 0 ? undefined : "2 3"}
                />
                <text
                  x={padL - 8}
                  y={y + 3}
                  textAnchor="end"
                  fill="var(--ink-muted)"
                  fontSize="9"
                  fontFamily="IBM Plex Mono, monospace"
                >
                  {val === 0 ? "0" : formatTokens(val)}
                </text>
              </g>
            );
          })}

          {/* Crisp stacked rectilinear bars */}
          {dailyBurn.map((day, i) => {
            const cx = padL + i * colW + colW / 2;
            const bx = cx - barW / 2;
            const totalH = (day.totalTokens / maxTotal) * innerH;
            const claudeH = (day.claudeTokens / maxTotal) * innerH;
            const codexH = (day.codexTokens / maxTotal) * innerH;
            const geminiH = (day.geminiTokens / maxTotal) * innerH;
            const baseY = padT + innerH;
            const isActive = i === activeIdx;

            return (
              <g
                key={day.date}
                style={{ cursor: "crosshair" }}
                onMouseEnter={() => setHoverIdx(i)}
              >
                {/* Invisible hit column */}
                <rect
                  x={padL + i * colW}
                  y={padT}
                  width={colW}
                  height={innerH + padB}
                  fill={isActive ? "var(--surface-hover)" : "transparent"}
                  opacity={isActive ? 0.6 : 0}
                />

                {/* Baseline tick if zero */}
                {day.totalTokens === 0 && (
                  <rect
                    x={bx}
                    y={baseY - 2}
                    width={barW}
                    height={2}
                    fill="var(--rule-strong)"
                  />
                )}

                {/* Stacked segments: Claude (bottom), Codex (middle), Gemini (top) */}
                {claudeH > 0 && (
                  <rect
                    x={bx}
                    y={baseY - claudeH}
                    width={barW}
                    height={Math.max(1.5, claudeH)}
                    fill="var(--bar-claude)"
                  />
                )}
                {codexH > 0 && (
                  <rect
                    x={bx}
                    y={baseY - claudeH - codexH}
                    width={barW}
                    height={Math.max(2, codexH)}
                    fill="var(--bar-codex)"
                  />
                )}
                {geminiH > 0 && (
                  <rect
                    x={bx}
                    y={baseY - claudeH - codexH - geminiH}
                    width={barW}
                    height={Math.max(2, geminiH)}
                    fill="var(--bar-gemini)"
                  />
                )}

                {/* Precision top cap marker when hovered */}
                {isActive && day.totalTokens > 0 && (
                  <line
                    x1={bx - 3}
                    y1={baseY - totalH - 3}
                    x2={bx + barW + 3}
                    y2={baseY - totalH - 3}
                    stroke="var(--signal-vermilion)"
                    strokeWidth="1.5"
                  />
                )}

                {/* Date label */}
                <text
                  x={cx}
                  y={chartH - 5}
                  textAnchor="middle"
                  fill={isActive ? "var(--ink)" : "var(--ink-muted)"}
                  fontSize="9.5"
                  fontWeight={isActive ? 600 : 400}
                  fontFamily="IBM Plex Mono, monospace"
                >
                  {day.label}
                </text>
              </g>
            );
          })}
        </svg>

        {activeDay && (
          <div className="chrono-hover-bar">
            <span>
              <strong style={{ color: "var(--ink)" }}>{activeDay.date}</strong>
              {" · "}합계 {formatTokens(activeDay.totalTokens)} tok
            </span>
            <span>
              CLAUDE {formatTokens(activeDay.claudeTokens)} · CODEX {formatTokens(activeDay.codexTokens)} · GEMINI{" "}
              {formatTokens(activeDay.geminiTokens)}
            </span>
          </div>
        )}
      </div>
    </section>
  );
};
