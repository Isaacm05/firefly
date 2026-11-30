# Firefly for Mac (prototype)

Menu bar app: the helper's instruction becomes steps, each step is located on a fresh screenshot and
highlighted with the "lantern" overlay, and the learner acts themselves. Firefly never clicks or types
(no synthetic input). Screenshots stay in memory only (NFR-03).

Built with SwiftPM, so full Xcode is not needed, only the Command Line Tools (`xcode-select --install`).
Requires macOS 14 or later.

## Run it (free, no API key)

```bash
cd client-macos
./scripts/bundle.sh     # builds build/Firefly.app, ad-hoc signed
open build/Firefly.app
```

1. Click the ring in the menu bar, then **Start Firefly**. macOS asks for Screen Recording the first time.
   Allow it in System Settings → Privacy & Security → Screen Recording, then open Firefly again.
2. Type what the helper said (any text in mock mode) and press **Show me**.
3. Click anywhere (or press a key) to advance. The app only notices that input happened.

Self-check (no screen, window or server needed): `swift build && .build/debug/Firefly --selftest`

## Mock vs live

With no `FIREFLY_API_URL` the app answers from canned responses (`mock-frameworks/plan.json`,
`locate.json`), so the highlight appears at the same spot every time. To use the real grounding API:

```bash
python backend/src/app.py            # serves http://127.0.0.1:8000 (needs GEMINI_API_KEY)
open --env FIREFLY_API_URL=http://127.0.0.1:8000 build/Firefly.app
```

`FIREFLY_MOCK=1` forces mock mode even when a URL is set.

## Layout

| File | Role |
|---|---|
| `Models.swift` | API types from `doc/api-contract.md`, normalized box to points |
| `Grounding.swift` | `/plan` and `/locate` client, plus the mock |
| `Capture.swift` | ScreenCaptureKit one-shot, scaled to 1280 px, JPEG in memory |
| `Overlay.swift` | click-through lantern, ring, firefly, chips, green confirmed state |
| `InputObserver.swift` | observe-only global click/key detection |
| `Session.swift` | the plan, locate, highlight, advance loop |
| `UI.swift` | menu bar icon (ring off, amber dot live) and the popover |

## Not yet

Voice (speech to text) and the settings window; multi-monitor sends only the screen under the mouse.
Key presses only advance a step after Input Monitoring is allowed; mouse clicks work without it.

## Test-only typed input

The bar can show a field for typing what the helper said, a stand-in for speech-to-text. It is off by default:

```bash
defaults write edu.purdue.firefly.mac testInput -bool true     # on
defaults delete edu.purdue.firefly.mac testInput               # off
```

Or launch with `FIREFLY_TEST_INPUT=1`. The text goes to /plan with an `X-Firefly-Test-Input` header, which the local backend lets beat a line typed in its terminal. Remove it when real speech-to-text lands.
