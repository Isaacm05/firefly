# Firefly for Mac (prototype)

Menu bar app: the helper's instruction becomes steps, each step is located on a fresh screenshot and
highlighted with the "lantern" overlay, and the learner acts themselves. Firefly never clicks or types
(no synthetic input). Screenshots stay in memory only (NFR-03).

This is a Mac prototype so the loop can be tested without a Windows machine. The Windows WPF client in
`client-windows/` is the build target.

## Prerequisites

- macOS 14 or later
- Command Line Tools: `xcode-select --install` (full Xcode is not needed, this is a SwiftPM project)
- Python 3.11+ (for the backend)
- A Gemini API key (only for live mode; mock mode needs nothing)

## Run it

### 1. Backend (terminal 1)

```bash
cd backend
cp .env.example .env        # then put your key in .env: GEMINI_API_KEY=...  (gitignored, never commit it)
./scripts/run_local.sh      # first run creates backend/.venv and installs src/requirements.txt
```

Wait for `Firefly grounding API on http://127.0.0.1:8000`. There is no speech-to-text yet, so **type what
the helper said into this terminal and press Enter** (for example `click the Print button`). The next
request from the app uses that line.

### 2. App (terminal 2)

```bash
cd client-macos
./scripts/bundle.sh         # builds build/Firefly.app, ad-hoc signed
open build/Firefly.app
```

1. Click the ring in the menu bar, pick Video call or Phone, then **Start Firefly**. The card says
   "Live: connected to the grounding API" when it finds the backend, or "Mock mode" when it does not.
2. The first time, macOS asks for Screen Recording. Allow Firefly in System Settings, Privacy & Security,
   Screen Recording, then open Firefly again.
3. The bar appears at the bottom of the screen. Type the instruction in the backend terminal (see above), and a ring,
   lantern and firefly point at the target.
4. Click the target yourself. The ring turns green and Firefly moves to the next step, then "All done!".
   The app only notices that a click happened; it never reads what you type.
5. **Stop** in the bar ends the session. **Settings** has text size, highlight color, light/dark, read
   aloud, captions and call type.

Without a backend or key the app answers from canned responses (`mock-frameworks/`), so the highlight
appears at the same spot every time. `FIREFLY_MOCK=1` forces mock mode, and `FIREFLY_API_URL=...` points the
app at a different server (for example a deployed one):

```bash
open --env FIREFLY_API_URL=https://example.invalid build/Firefly.app
```

## Checks

None of these need Screen Recording or a server:

```bash
swift build && .build/debug/Firefly --selftest     # decoding, coordinate mapping, JPEG, bar placement
.build/debug/Firefly --render /tmp/firefly-ui      # writes PNGs of the cards and highlight, light and dark
.build/debug/Firefly --probe                       # finds the backend and sends one synthetic /plan request
```

## Troubleshooting

- **No menu bar icon:** a menu bar manager (Ice, Bartender) may have hidden it. Reveal it from the manager.
- **Asks for Screen Recording every time:** reset and re-allow once: `tccutil reset ScreenCapture edu.purdue.firefly.mac`, then
  reopen. Rebuilds keep the permission because the signature pins the bundle id.
- **"Something went wrong":** look at the backend terminal. A missing or bad `GEMINI_API_KEY` shows up there
  as a 502 `model_error`.
- **First click does nothing in another app:** Firefly's windows are non-activating so this should not
  happen. If it does, please file an issue with the app name.

## Layout

| File | Role |
|---|---|
| `Models.swift` | API types from `doc/api-contract.md`, normalized box to points |
| `Grounding.swift` | `/plan` and `/locate` client, backend detection, plus the mock |
| `Capture.swift` | ScreenCaptureKit one-shot of the screen under the mouse, scaled to 1280 px, JPEG in memory |
| `Overlay.swift` | click-through lantern, ring, firefly with trail, label pill, green confirmed state |
| `InputObserver.swift` | observe-only global click/key detection |
| `Session.swift` | the plan, locate, highlight, advance loop |
| `UI.swift` | Lime palette, menu bar icon, start card, control bar, stopped toast, window placement |
| `Settings.swift` | saved preferences, read aloud, the settings card |
| `SelfTest.swift` | `--selftest`, `--render`, `--probe` |

## Not yet

Voice (speech to text, issue #54) and multi-monitor (only the screen under the mouse is sent). Key presses
only advance a step after Input Monitoring is allowed; mouse clicks work without it. Distribution: the app is
ad-hoc signed, so another Mac needs right-click, Open the first time (no Developer ID or notarization yet).

## Test-only typed input

The bar can show a field for typing what the helper said, a stand-in for speech-to-text. It is off by default:

```bash
defaults write edu.purdue.firefly.mac testInput -bool true     # on
defaults delete edu.purdue.firefly.mac testInput               # off
```

Or launch with `FIREFLY_TEST_INPUT=1`. The text goes to /plan with an `X-Firefly-Test-Input` header, which the local backend lets beat a line typed in its terminal (needs the backend change from the sibling PR). Remove it when real speech-to-text lands (#54).
