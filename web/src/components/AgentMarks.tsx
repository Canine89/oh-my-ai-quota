import React from "react";

interface Props {
  agentId: string;
}

export const AgentMark: React.FC<Props> = ({ agentId }) => {
  switch (agentId) {
    case "antigravity":
      // Precision orbital delta mark
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <path d="M7 1.5L12.2 11.5H1.8L7 1.5Z" stroke="currentColor" strokeWidth="1.25" strokeLinejoin="miter" />
          <circle cx="7" cy="8.2" r="1.4" fill="currentColor" />
        </svg>
      );
    case "codex":
      // Concentric terminal bracket / octagon
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <rect x="2" y="2" width="10" height="10" stroke="currentColor" strokeWidth="1.25" />
          <path d="M5 5.2L7 7L5 8.8" stroke="currentColor" strokeWidth="1.25" strokeLinecap="square" />
          <line x1="7.8" y1="8.8" x2="9.8" y2="8.8" stroke="currentColor" strokeWidth="1.25" />
        </svg>
      );
    case "claude":
      // Precision 8-ray sunburst reticle
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <line x1="7" y1="1.2" x2="7" y2="12.8" stroke="currentColor" strokeWidth="1.25" />
          <line x1="1.2" y1="7" x2="12.8" y2="7" stroke="currentColor" strokeWidth="1.25" />
          <line x1="2.9" y1="2.9" x2="11.1" y2="11.1" stroke="currentColor" strokeWidth="1.1" />
          <line x1="11.1" y1="2.9" x2="2.9" y2="11.1" stroke="currentColor" strokeWidth="1.1" />
        </svg>
      );
    case "cursor":
      // Isometric directional cube pointer
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <polygon points="7,1.4 12.2,4.4 12.2,9.6 7,12.6 1.8,9.6 1.8,4.4" stroke="currentColor" strokeWidth="1.2" />
          <polyline points="1.8,4.4 7,7.2 12.2,4.4" stroke="currentColor" strokeWidth="1.1" />
          <line x1="7" y1="7.2" x2="7" y2="12.6" stroke="currentColor" strokeWidth="1.1" />
        </svg>
      );
    case "gemini":
      // 4-point astroid diamond
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <path d="M7 1.2L8.7 5.3L12.8 7L8.7 8.7L7 12.8L5.3 8.7L1.2 7L5.3 5.3L7 1.2Z" stroke="currentColor" strokeWidth="1.2" strokeLinejoin="miter" />
        </svg>
      );
    default:
      // Branching node mark for GitHub / Copilot
      return (
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" aria-hidden="true">
          <circle cx="4" cy="3.5" r="1.5" stroke="currentColor" strokeWidth="1.2" />
          <circle cx="4" cy="10.5" r="1.5" stroke="currentColor" strokeWidth="1.2" />
          <circle cx="10.5" cy="7" r="1.5" stroke="currentColor" strokeWidth="1.2" />
          <path d="M4 5V9M5.5 7H9" stroke="currentColor" strokeWidth="1.2" />
        </svg>
      );
  }
};
