import React from "react";
import { statusTone } from "../utils/format";

interface Props {
  percent?: number | null;
  segments?: number;
  height?: number;
  isStale?: boolean;
  showScale?: boolean;
  accentHealthy?: boolean;
}

export const SegmentedGauge: React.FC<Props> = ({
  percent,
  segments = 36,
  height = 12,
  isStale = false,
  showScale = false,
  accentHealthy = false,
}) => {
  const clamped = Math.max(0, Math.min(100, percent ?? 0));
  const filledCount = Math.round((clamped / 100) * segments);
  const tone = statusTone(percent, isStale);
  const toneClass =
    tone === "critical"
      ? "tone-critical"
      : tone === "caution"
        ? "tone-caution"
        : accentHealthy
          ? "tone-accent"
          : "tone-healthy";

  return (
    <div className="seg-gauge-wrap">
      <div
        className="seg-gauge-track"
        style={{
          gridTemplateColumns: `repeat(${segments}, minmax(0, 1fr))`,
          height: `${height}px`,
        }}
        role="progressbar"
        aria-valuenow={Math.round(clamped)}
        aria-valuemin={0}
        aria-valuemax={100}
      >
        {Array.from({ length: segments }, (_, i) => {
          const isFilled = i < filledCount;
          return (
            <div
              key={i}
              className={`seg-tick${isFilled ? ` filled ${toneClass}` : ""}`}
            />
          );
        })}
      </div>
      {showScale && (
        <div className="seg-scale">
          <span>0%</span>
          <span>25%</span>
          <span>50%</span>
          <span>75%</span>
          <span>100%</span>
        </div>
      )}
    </div>
  );
};
