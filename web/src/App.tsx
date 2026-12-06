import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  AgentStatus,
  TelemetrySnapshot,
  ThemeMode,
  UpdateStatus,
  ViewTab,
} from "./types";
import {
  formatClock,
  formatPercent,
  formatTokens,
  statusTone,
} from "./utils/format";
import { AgentMark } from "./components/AgentMarks";
import { SegmentedGauge } from "./components/SegmentedGauge";
import { BurnChronogram } from "./components/BurnChronogram";
import { AgentInspector } from "./components/AgentInspector";
import { AgentLedger } from "./components/AgentLedger";

const postNative = (msg: Record<string, unknown>) => {
  try {
    window.webkit?.messageHandlers?.quota?.postMessage(msg);
  } catch {
    // Running in standalone browser preview mode
  }
};

export const App: React.FC = () => {
  const [snapshot, setSnapshot] = useState<TelemetrySnapshot | null>(null);
  const [loading, setLoading] = useState<boolean>(true);
  const [updateStatus, setUpdateStatus] = useState<UpdateStatus | null>(null);
  const [bannerDismissed, setBannerDismissed] = useState<boolean>(false);
  const [selectedId, setSelectedId] = useState<string>("antigravity");
  const [tab, setTab] = useState<ViewTab>("overview");
  const topbarRightRef = useRef<HTMLDivElement | null>(null);
  const [theme, setTheme] = useState<ThemeMode>(() => {
    const saved = localStorage.getItem("quotameter-theme");
    return saved === "graphite" ? "graphite" : "paper";
  });

  // Report exact width of topbar-right interactive controls to native DraggableWebView
  useEffect(() => {
    const el = topbarRightRef.current;
    if (!el) return;
    const report = () => {
      const w = Math.ceil(el.getBoundingClientRect().width);
      postNative({ type: "setNoDragWidth", width: w });
    };
    report();
    const ro = new ResizeObserver(report);
    ro.observe(el);
    return () => ro.disconnect();
  }, [updateStatus, snapshot]);

  useEffect(() => {
    document.documentElement.setAttribute("data-theme", theme);
    localStorage.setItem("quotameter-theme", theme);
    postNative({ type: "setTheme", theme });
  }, [theme]);

  // Register native macOS WKWebView bridge hooks
  useEffect(() => {
    window.__QUOTA_RECEIVE__ = (data: TelemetrySnapshot) => {
      setSnapshot(data);
      setLoading(false);
    };
    window.__QUOTA_LOADING__ = (isLoading: boolean) => {
      setLoading(isLoading);
    };
    window.__QUOTA_UPDATE__ = (status: UpdateStatus) => {
      setUpdateStatus(status);
      if (status.updateAvailable) {
        setBannerDismissed(false);
      }
    };

    if (window.webkit?.messageHandlers?.quota) {
      postNative({ type: "ready" });
    } else {
      fetch("./snapshot.json")
        .then((r) => (r.ok ? r.json() : null))
        .then((data) => {
          if (data) {
            setSnapshot(data);
            setLoading(false);
          }
        })
        .catch(() => {});
    }

    return () => {
      delete window.__QUOTA_RECEIVE__;
      delete window.__QUOTA_LOADING__;
      delete window.__QUOTA_UPDATE__;
    };
  }, []);

  const handleRefresh = useCallback(() => {
    setLoading(true);
    if (window.webkit?.messageHandlers?.quota) {
      postNative({ type: "refresh" });
    } else {
      fetch(`./snapshot.json?t=${Date.now()}`)
        .then((r) => (r.ok ? r.json() : null))
        .then((data) => {
          if (data) setSnapshot(data);
        })
        .finally(() => setLoading(false));
    }
  }, []);

  const handleCopyPath = useCallback((text: string) => {
    if (window.webkit?.messageHandlers?.quota) {
      postNative({ type: "copyText", text });
    } else if (navigator.clipboard) {
      navigator.clipboard.writeText(text).catch(() => {});
    }
  }, []);

  // Keyboard shortcuts: 1-6 jump agent, R refresh, T toggle theme
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.metaKey && e.key.toLowerCase() === "r") {
        e.preventDefault();
        handleRefresh();
        return;
      }
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      if (e.key >= "1" && e.key <= "6" && snapshot) {
        const idx = Number(e.key) - 1;
        if (snapshot.agents[idx]) {
          setSelectedId(snapshot.agents[idx].id);
          setTab("overview");
        }
      } else if (e.key.toLowerCase() === "t") {
        setTheme((prev) => (prev === "paper" ? "graphite" : "paper"));
      } else if (e.key.toLowerCase() === "l") {
        setTab((prev) => (prev === "overview" ? "ledger" : "overview"));
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [handleRefresh, snapshot]);

  const selectedAgent: AgentStatus | null = useMemo(() => {
    if (!snapshot || snapshot.agents.length === 0) return null;
    return (
      snapshot.agents.find((a) => a.id === selectedId) || snapshot.agents[0]
    );
  }, [snapshot, selectedId]);

  // Hero readout picks the tightest active (non-stale preferred) quota window
  const heroQuota = useMemo(() => {
    if (!snapshot) return null;
    let best: {
      agent: AgentStatus;
      rem: number;
      label: string;
      resetHuman?: string | null;
      isStale: boolean;
    } | null = null;

    for (const ag of snapshot.agents) {
      for (const b of ag.buckets) {
        if (b.remainingPercent === null || b.remainingPercent === undefined) continue;
        if (b.isStale) continue;
        if (!best || b.remainingPercent < best.rem) {
          best = {
            agent: ag,
            rem: b.remainingPercent,
            label: b.label,
            resetHuman: b.resetHuman,
            isStale: b.isStale,
          };
        }
      }
    }
    return best;
  }, [snapshot]);

  const heroTone = statusTone(heroQuota?.rem, heroQuota?.isStale);

  return (
    <div className="shell">
      {/* Top Instrument Strip (native macOS draggable header) */}
      <header className="topbar">
        <div className="topbar-left">
          <div className="brand-mark">
            <span className={`live-led${loading ? " syncing" : ""}`} />
            <span className="brand-title">OH MY AI QUOTA</span>
          </div>
          <span className="brand-divider">//</span>
          <span className="brand-sub">LOCAL AGENT TELEMETRY</span>
        </div>

        <div className="topbar-right" ref={topbarRightRef}>
          {updateStatus?.updateAvailable ? (
            <button
              type="button"
              className="update-signal-btn"
              onClick={() => {
                setBannerDismissed(false);
                postNative({ type: "installUpdate" });
              }}
              disabled={updateStatus.state === "downloading" || updateStatus.state === "installing"}
            >
              ↑ v{updateStatus.latestVersion} UPDATE
            </button>
          ) : (
            <button
              type="button"
              className="version-chip-btn"
              title="GitHub 최신 버전 확인"
              onClick={() => postNative({ type: "checkUpdate" })}
            >
              {updateStatus?.state === "checking"
                ? "CHECKING..."
                : `v${updateStatus?.currentVersion || "1.0.0"}`}
            </button>
          )}

          {snapshot && (
            <span className="sync-meta">
              SYNC {formatClock(snapshot.generatedAt)}
            </span>
          )}

          <div className="seg-group" role="tablist">
            <button
              type="button"
              role="tab"
              aria-selected={tab === "overview"}
              className={`seg-btn${tab === "overview" ? " active" : ""}`}
              onClick={() => setTab("overview")}
            >
              OVERVIEW
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={tab === "ledger"}
              className={`seg-btn${tab === "ledger" ? " active" : ""}`}
              onClick={() => setTab("ledger")}
            >
              LEDGER
            </button>
          </div>

          <div className="seg-group" aria-label="Theme Switch">
            <button
              type="button"
              className={`seg-btn${theme === "paper" ? " active" : ""}`}
              onClick={() => setTheme("paper")}
            >
              PAPER
            </button>
            <button
              type="button"
              className={`seg-btn${theme === "graphite" ? " active" : ""}`}
              onClick={() => setTheme("graphite")}
            >
              GRAPHITE
            </button>
          </div>

          <button
            type="button"
            className="action-btn"
            onClick={handleRefresh}
            disabled={loading}
          >
            {loading ? "SYNCING" : "REFRESH ⌘R"}
          </button>
        </div>
      </header>

      {/* Auto-Update Signal Banner */}
      {updateStatus &&
        !bannerDismissed &&
        (updateStatus.updateAvailable || updateStatus.state === "error") && (
          <div className="update-banner">
            <div className="update-banner-left">
              <span className="update-banner-badge">
                {updateStatus.state === "downloading"
                  ? "DOWNLOADING"
                  : updateStatus.state === "installing"
                    ? "VERIFYING & INSTALLING"
                    : updateStatus.state === "error"
                      ? "UPDATE NOTICE"
                      : `UPDATE SIGNAL // v${updateStatus.latestVersion}`}
              </span>
              <span className="update-banner-msg">
                {updateStatus.message ||
                  `새 버전 v${updateStatus.latestVersion}이 GitHub에 게시되었습니다.`}
              </span>
            </div>
            <div className="update-banner-actions">
              {updateStatus.updateAvailable && (
                <button
                  type="button"
                  className="update-signal-btn"
                  disabled={
                    updateStatus.state === "downloading" ||
                    updateStatus.state === "installing"
                  }
                  onClick={() => postNative({ type: "installUpdate" })}
                >
                  {updateStatus.state === "downloading"
                    ? "다운로드 중..."
                    : updateStatus.state === "installing"
                      ? "서명 검증·설치 중..."
                      : "지금 자동 업데이트"}
                </button>
              )}
              {updateStatus.releaseUrl && (
                <button
                  type="button"
                  className="action-btn"
                  onClick={() =>
                    postNative({ type: "openURL", url: updateStatus.releaseUrl })
                  }
                >
                  RELEASE NOTES
                </button>
              )}
              <button
                type="button"
                className="version-chip-btn"
                onClick={() => setBannerDismissed(true)}
              >
                ✕
              </button>
            </div>
          </div>
        )}

      {/* Main Content */}
      {!snapshot ? (
        <div className="calibrating-screen">
          <span className="micro-label">INITIALIZING TELEMETRY CHANNELS</span>
          <div className="calibrating-title">Calibrating local agents…</div>
          <span className="font-mono" style={{ fontSize: "11px", color: "var(--ink-muted)" }}>
            Antigravity · Codex · Claude Code · Cursor · Gemini · GitHub
          </span>
        </div>
      ) : tab === "ledger" ? (
        <AgentLedger
          snapshot={snapshot}
          onSelectAgent={(id) => {
            setSelectedId(id);
            setTab("overview");
          }}
        />
      ) : (
        <main className="workspace">
          {/* Upper Hero Telemetry Band */}
          <section className="hero-band">
            <div className="hero-primary">
              <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                <span className="micro-label">
                  PRIMARY HEADROOM // TIGHTEST LIVE WINDOW
                </span>
                <span className="micro-label">
                  {snapshot.hostName.toUpperCase()}
                </span>
              </div>

              <div className="hero-readout-row">
                <div className="hero-number-group">
                  <span className={`hero-big-number tone-${heroTone}`}>
                    {heroQuota ? formatPercent(heroQuota.rem) : "—"}
                  </span>
                  <div className="hero-caption-col">
                    <span className="hero-agent-editorial">
                      {heroQuota ? heroQuota.agent.name : "No Live Quota"}
                    </span>
                    <span className="hero-window-sub">
                      {heroQuota ? heroQuota.label : "로컬 세션 모니터링 중"}
                    </span>
                  </div>
                </div>

                {heroQuota?.resetHuman && (
                  <div className="hero-reset-box">
                    <span className="micro-label">WINDOW RESET</span>
                    <span className="hero-reset-val">{heroQuota.resetHuman}</span>
                  </div>
                )}
              </div>

              <SegmentedGauge
                percent={heroQuota?.rem ?? 0}
                segments={54}
                height={15}
                isStale={heroQuota?.isStale}
                showScale
              />
            </div>

            {/* Right Technical Specification Plate */}
            <div className="hero-specs">
              <div className="spec-row">
                <div className="spec-key">
                  <span className="spec-key-main">ACTIVE AGENTS</span>
                  <span className="spec-key-sub">설치 및 로그인 감지</span>
                </div>
                <div className="spec-val-group">
                  <span className="spec-val">
                    {snapshot.summary.loggedInCount} / {snapshot.summary.installedCount}
                  </span>
                  <span className="spec-unit">ONLINE</span>
                </div>
              </div>

              <div className="spec-row">
                <div className="spec-key">
                  <span className="spec-key-main">5-HOUR BURN</span>
                  <span className="spec-key-sub">로컬 로그 실시간 집계</span>
                </div>
                <div className="spec-val-group">
                  <span className="spec-val">
                    {formatTokens(snapshot.summary.totalTokens5h)}
                  </span>
                  <span className="spec-unit">TOK</span>
                </div>
              </div>

              <div className="spec-row">
                <div className="spec-key">
                  <span className="spec-key-main">7-DAY CUMULATIVE</span>
                  <span className="spec-key-sub">
                    최근 24시간 {formatTokens(snapshot.summary.totalTokens24h)} tok
                  </span>
                </div>
                <div className="spec-val-group">
                  <span className="spec-val">
                    {formatTokens(snapshot.summary.totalTokens7d)}
                  </span>
                  <span className="spec-unit">TOK</span>
                </div>
              </div>
            </div>
          </section>

          {/* Lower Asymmetric Split: Agent Matrix + Chronogram (Left) / Precision Inspector (Right) */}
          <div className="overview-body">
            <div className="left-column">
              <div className="section-header">
                <span className="micro-label">
                  AGENT HEADROOM MATRIX // KEYS 1–{snapshot.agents.length}
                </span>
                <span className="section-header-right">
                  SELECT ROW TO INSPECT
                </span>
              </div>

              <div className="agent-list">
                {snapshot.agents.map((ag) => {
                  const isSel = selectedAgent?.id === ag.id;
                  const primaryBucket =
                    ag.buckets.find(
                      (b) =>
                        ag.primaryWindowLabel &&
                        b.label === ag.primaryWindowLabel
                    ) ||
                    ag.buckets.find(
                      (b) =>
                        ag.primaryRemainingPercent != null &&
                        b.remainingPercent === ag.primaryRemainingPercent
                    ) ||
                    ag.buckets.find((b) => !b.isStale) ||
                    ag.buckets[0];
                  const hasQuota =
                    ag.primaryRemainingPercent !== null &&
                    ag.primaryRemainingPercent !== undefined;
                  const tone = statusTone(
                    ag.primaryRemainingPercent,
                    primaryBucket?.isStale
                  );

                  return (
                    <button
                      type="button"
                      key={ag.id}
                      className={`agent-row${isSel ? " selected" : ""}`}
                      onClick={() => setSelectedId(ag.id)}
                    >
                      {/* Col 1: Identity */}
                      <div className="agent-id-col">
                        <div className="agent-mark-box">
                          <AgentMark agentId={ag.id} />
                        </div>
                        <div className="agent-name-stack">
                          <div className="agent-index-line">
                            <span className="agent-code">{ag.indexCode}</span>
                            {ag.plan && (
                              <span className="agent-plan-tag">{ag.plan}</span>
                            )}
                          </div>
                          <span className="agent-name">{ag.name}</span>
                        </div>
                      </div>

                      {/* Col 2: Hardware Gauge OR Live Local Telemetry Strip */}
                      <div className="agent-meter-col">
                        {hasQuota ? (
                          <>
                            <div className="agent-meter-meta">
                              <span className="meter-window-name">
                                {ag.primaryWindowLabel || primaryBucket?.label}
                              </span>
                              <span
                                className={`meter-reset-chip${primaryBucket?.isStale ? " stale" : ""}`}
                              >
                                {primaryBucket?.resetHuman
                                  ? primaryBucket.isStale
                                    ? primaryBucket.resetHuman
                                    : `리셋 ${primaryBucket.resetHuman}`
                                  : ag.sourceLabel}
                              </span>
                            </div>
                            <SegmentedGauge
                              percent={ag.primaryRemainingPercent}
                              segments={32}
                              height={10}
                              isStale={primaryBucket?.isStale}
                            />
                          </>
                        ) : (
                          <>
                            <div className="agent-meter-meta">
                              <span className="meter-window-name">
                                {ag.account || ag.vendor}
                              </span>
                              <span className="meter-reset-chip">
                                {ag.sourceLabel}
                              </span>
                            </div>
                            <div className="agent-stat-inline">
                              {ag.extraMetrics.slice(0, 2).map((m, idx) => (
                                <span key={idx} className="inline-kv">
                                  <span className="inline-kv-k">{m.label}</span>
                                  <span className="inline-kv-v">{m.value}</span>
                                </span>
                              ))}
                            </div>
                          </>
                        )}
                      </div>

                      {/* Col 3: Primary Numeric Readout */}
                      <div className="agent-value-col">
                        {hasQuota ? (
                          <>
                            <span className={`agent-pct-readout tone-${tone}`}>
                              {formatPercent(ag.primaryRemainingPercent)}
                            </span>
                            <span className="agent-sub-readout">
                              {primaryBucket?.isStale ? "CACHED" : "REMAINING"}
                            </span>
                          </>
                        ) : ag.tokens7d > 0 ? (
                          <>
                            <span className="agent-pct-readout">
                              {formatTokens(ag.tokens7d)}
                            </span>
                            <span className="agent-sub-readout">7D TOKENS</span>
                          </>
                        ) : (
                          <>
                            <span className="agent-pct-readout tone-muted">
                              {ag.loggedIn ? "ACTIVE" : "OFFLINE"}
                            </span>
                            <span className="agent-sub-readout">
                              {ag.loggedIn ? "SIGNED IN" : "NO AUTH"}
                            </span>
                          </>
                        )}
                      </div>
                    </button>
                  );
                })}
              </div>

              {/* 7-Day Real Token Burn Chronogram */}
              <BurnChronogram dailyBurn={snapshot.dailyBurn} />
            </div>

            {/* Right Precision Inspector */}
            {selectedAgent && (
              <AgentInspector
                agent={selectedAgent}
                onCopyPath={handleCopyPath}
              />
            )}
          </div>
        </main>
      )}
    </div>
  );
};
