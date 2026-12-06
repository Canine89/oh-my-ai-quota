# Oh My AI Quota

macOS에 설치·로그인된 AI 에이전트(**Antigravity, Codex CLI, Claude Code, Cursor, Gemini CLI, GitHub/Copilot**)의 잔여 토큰 한도와 로컬 사용량을 상시 모니터링하는 **Apple 공증 완료 네이티브 macOS 앱**입니다.

## 다운로드 및 설치 (구독자용)
1. [GitHub Releases 최신 버전](https://github.com/Canine89/oh-my-ai-quota/releases/latest)에서 `oh-my-ai-quota-*.dmg` 파일을 다운로드합니다.
2. DMG를 열고 **`oh-my-ai-quota.app`** 을 **Applications(응용 프로그램)** 폴더로 드래그합니다.
3. Apple Developer ID 서명 및 공식 공증(Notarization)이 완료되어 macOS Gatekeeper 경고 없이 안전하게 바로 실행됩니다.

## 자동 업데이트 신호 & 원클릭 반영
- 앱이 실행될 때와 2시간마다 자동으로 GitHub Releases의 최신 버전을 확인합니다.
- 새 버전이 게시되면 **macOS 알림 + 메뉴 막대 `↑` 표시 + 대시보드 상단 Vermilion 업데이트 배너**로 즉시 알려줍니다.
- **지금 자동 업데이트**를 누르면 공증된 `.zip` 패키지를 내려받아 **Apple Developer ID 서명 및 Team ID를 검증**한 뒤 안전하게 교체·재실행합니다.

## 주요 기능 및 디자인 철학
- **네이티브 macOS 셸 (`Swift` + `AppKit` + `NSStatusItem` + `WKWebView`)**: Electron 없이 가볍게 동작하며 창을 닫아도(`⌘W`) 메뉴 막대에 상주해 60초마다 자동 갱신합니다.
- **Anti-AI-Slop 계측기 미학**: 보라·네온 그라데이션이나 글래스모피즘을 배제하고 Dieter Rams(Braun) · 스위스 타이포그래피 계측기 철학의 **`PAPER`** / **`GRAPHITE`** 2종 테마와 1px 헤어라인 그리드, 세그먼트 VU 게이지, 직각 스택 크로노그램으로 구성했습니다.
- **로컬 전용 읽기 안전성**: 외부 서버로 대화나 토큰을 전송하지 않으며, 로컬 세션 파일과 공식 CLI만 읽기 전용으로 집계합니다.

## 새 버전 배포 방법 (개발자용)
소스를 수정한 뒤 아래 한 줄만 실행하면 버전 반영 → 빌드 → Developer ID 서명 → Apple 공증·스테이플링 → GitHub 푸시 → GitHub Release 게시까지 자동으로 완료되며, 구독자 앱에 업데이트 신호가 자동으로 전달됩니다.

```bash
./scripts/release.sh 1.0.1 --publish
```

## 단축키
- `1` ~ `6`: 에이전트 인스펙터 전환
- `T`: `PAPER` / `GRAPHITE` 테마 전환
- `L`: `OVERVIEW` / `LEDGER` 뷰 전환
- `⌘R`: 즉시 새로고침 / `⌘U`: 업데이트 확인
- `⌘W`: 메뉴 막대로 숨기기 / `⌘Q`: 종료
