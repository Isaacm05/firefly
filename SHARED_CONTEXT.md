# Firefly shared context

> [!NOTE]
> The team's living notes: what we decided, how it's built, and what's still open. Teammates
> edit this on the website, and everyone's Claude Code, Codex and Antigravity sessions read it
> on open and add to it on stop. Keep it short and skimmable; detail belongs in `doc/`.

## What Firefly is

**The helper speaks, Firefly highlights, the learner acts.** A remote helper gives a spoken
instruction over an existing call (Zoom, FaceTime, phone). Firefly finds the target and
highlights it on the learner's screen, camera view or AR glasses.

> [!IMPORTANT]
> Firefly **never** clicks or types for the learner. No synthetic input, ever.

- Building our own calling platform is out of scope.
- Purdue ECE 49595 senior design, Team 4: Natalia Hombs, Isaac Mei, Nate Brodie, Alan Yee.

## Decisions

| Area | Decision |
|---|---|
| Backend | One AWS Lambda + API Gateway is the only caller of Gemini, so the API key never ships to clients. |
| Grounding | Single-pass Gemini vision-language grounding, not RAG. Boxes are normalized 0 to 1, top-left origin. |
| Compound steps | "Log into the portal" splits into ordered steps, each grounded on a fresh screenshot. |
| Step completion | A passive, observe-only input hook notices a click or keypress. It never reads content. |
| Privacy (NFR-03) | Audio, screenshots and camera frames stay in RAM and are freed within 2 s. Nothing raw touches disk. |
| AR glasses | HoloKit X ($129, Unity/C# on ARFoundation). Meta Ray-Ban Display is a fallback only. |
| Cloud | Stay on AWS (not Cloudflare). Gemini's ~1 s call dominates latency, not the edge hop. |
| Clients (2026-12-08) | Native shells over one shared C++ core: WPF on Windows, Swift on macOS and iPhone, Kotlin on Android (under evaluation), Unity + HoloKit for AR (stretch). Replaces the React Native / Flutter plan. |
| Camera tracking | OpenCV ORB (detect/match) + CSRT (track) in the C++ core. No per-frame cloud call. |
| Speech-to-text | whisper.cpp on device; Amazon Transcribe only as a fallback when the device can't keep up. |

## Tech stack

> [!DECISION]
> As of 2026-12-08. Stay on AWS (not Cloudflare). Native Swift/Kotlin apps, not React Native.
> One shared C++ core so every platform gets identical accuracy. Apple Vision was considered
> for iPhone tracking, but OpenCV stays for consistency.

### How it connects

```
  HELPER speaks over Zoom / FaceTime / phone
        │ call audio
        ▼
┌─ LEARNER'S DEVICE ──────────────────────────────────────────────────────────┐
│                                                                             │
│  Native client: Windows (C# WPF) · macOS / iPhone (Swift) ·                 │
│                 Android (Kotlin) · AR (Unity + HoloKit)                     │
│    mic + loopback capture ──┐                    ┌── screenshot / camera    │
│                             ▼                    │   frame                  │
│  ┌─ Shared C++ core (P/Invoke · JNI · Swift interop · Unity plugin) ─────┐  │
│  │  WebRTC APM ─► Silero VAD ─► whisper.cpp ─► MiniLM: instruction?      │  │
│  │  (echo/noise)  (speech on/off) (text)        (yes → done talking)     │  │
│  │                                   │                                   │  │
│  │  OpenCV CSRT track + ORB recover ◄┼── box (camera / AR mode)          │  │
│  └───────────────────────────────────┼───────────────────────────────────┘  │
│                                      │ instruction + image (RAM only)       │
└──────────────────────────────────────┼──────────────────────────────────────┘
          ▲                            ▼  HTTPS + short-lived JWT
          │               ┌─ AWS ──────────────────────────────────────┐
          │               │ API Gateway (checks JWT) ─► Lambda (Python)│
          │               │   key in Secrets Manager                   │
          │               │   ├─► Gemini: bounding box + confidence    │
          │               │   └─► Amazon Transcribe (phone fallback)   │
          │               └───────────────────────┬────────────────────┘
          │     steps + normalized boxes          │
          └───────────────────────────────────────┘
                     │
                     ▼
  Overlay highlights the target ─► LEARNER clicks it themselves
  (click / field change seen by an observe-only hook ─► next step)
```

The Lambda is pre-warmed when speech detection starts, so its cold start hides behind
transcription.

*(optional)* marks tools we may use but haven't committed to.

### Shared core engine

- **Language:** C++ (CMake + Ninja)
- **Noise and echo cleanup:** WebRTC Audio Processing
- **Speech detection:** Silero VAD (ONNX Runtime)
- **On-device transcription:** whisper.cpp (Core ML + Metal on Apple, CPU elsewhere)
- **Instruction classification:** MiniLM (ONNX Runtime, Core ML on Apple)
- **Object tracking:** OpenCV (CSRT tracking, ORB recovery)
- **Model training:** Python + Hugging Face Transformers, exported to ONNX with Optimum
- **Bindings:** P/Invoke (C#), JNI (Kotlin), Swift C++ interop
- **Testing:** behave (feature tests on recorded audio/video clips), GoogleTest (unit tests)
- *(optional)* **Python binding for behave:** pybind11 or ctypes

### Windows client

- **Language / framework:** C#, WPF
- **Mic and loopback capture:** NAudio (WASAPI)
- **Screenshots:** Windows.Graphics.Capture
- **Click detection:** low-level mouse hook
- **Field-change detection:** UI Automation
- **Read aloud:** System.Speech
- **Installer:** MSIX
- **Testing:** xUnit
- *(optional)* **Hide overlay from screen capture:** SetWindowDisplayAffinity

### macOS client

- **Language / framework:** Swift, SwiftUI / AppKit
- **Loopback audio and screenshots:** ScreenCaptureKit
- **Mic capture:** AVAudioEngine
- **Click detection:** CGEventTap
- **Field-change detection:** Accessibility API
- **Read aloud:** AVSpeechSynthesizer
- **Testing:** XCTest / XCUITest
- *(optional)* **Hide overlay from screen capture:** `sharingType = .none`

### iPhone client

- **Language / framework:** Swift, SwiftUI + AVFoundation
- **Mic capture:** AVAudioEngine
- **Read aloud:** AVSpeechSynthesizer
- **Testing:** XCTest / XCUITest (iOS Simulator + physical iPhone)

### Android client (under evaluation)

- **Language / framework:** Kotlin, Jetpack Compose + CameraX
- **Mic capture:** AudioRecord
- **Read aloud:** Android TextToSpeech
- **Testing:** JUnit + Espresso (Android Emulator with webcam)

### AR client (stretch)

- **Language / framework:** C#, Unity + AR Foundation
- **AR glasses connection:** HoloKit Unity SDK
- **Testing:** Unity Test Framework

### Cloud / backend

- **Language:** Python
- **Secure Gemini proxy:** AWS Lambda + API Gateway
- **Session tokens:** short-lived JWT, issued by Lambda and checked by API Gateway
- **API key storage:** AWS Secrets Manager
- **Target location (bounding box + confidence):** Google Gemini API (exact model version still to be named)
- **Fallback phone transcription:** Amazon Transcribe
- **Latency:** pre-warm the Lambda when speech detection starts
- **Testing:** pytest
- *(optional)* **Infrastructure as code:** AWS SAM or CDK
- *(optional)* **Logs and latency monitoring:** CloudWatch

### Development workflow

- **Version control and CI:** GitHub + GitHub Actions
- *(optional)* **Linting and secret scanning:** ruff, gitleaks
- *(optional)* **Privacy verification:** ProcMon (already in the verification plan)
- *(optional)* **Mac / iPhone / Android distribution:** notarized DMG, TestFlight, Play Console (not yet decided)

Not in the repo yet: `core/`, the CMake build, iPhone/Android/AR code, JWT auth, Secrets
Manager, behave/GoogleTest CI jobs.

## Scope and requirements (SDP)

From the Software Development Plan. Full text: the SDP PDF in the repo root.

- **In scope:** SYS-01 speech capture + transcription, SYS-02 instruction boundary detection,
  SYS-03 on-screen target detection, SYS-04 highlight rendering, SYS-05 real-time camera view
  with OpenCV (Windows webcam).
- **Under evaluation:** SYS-06 iOS app, SYS-07 macOS/Android, SYS-08 AR glasses, SYS-09 saved
  instructions + playback. (We're building macOS already; the SDP still lists it here.)
- **Out of scope:** an AI teacher, one helper teaching many learners, remote control,
  autonomous task completion, our own calling platform.

| Target | Number |
|---|---|
| Speech end → transcript (FR-03) | ≤ 2 s, word error rate ≤ 15% |
| Instruction vs small talk (FR-04) | ≤ 1 s, 18/20 right each way |
| Instruction complete (FR-05) | 0.5 s of silence (tunable) |
| Screenshot after instruction (FR-07) | 1 capture, ≤ 100 ms |
| Target found (FR-08) | ≤ 8 s in 90% of requests, 90% accurate |
| Box accuracy (FR-09) | IoU ≥ 0.5; no highlight if malformed, < 70% confident or > 10 s |
| Highlight placement (FR-10) | within 10 px of target center, 1080p–4K, 100–150% scaling |
| Completion (FR-12) | click inside, dismiss, or 15 s timeout; highlight gone in ≤ 500 ms |
| Camera (FR-13 to FR-15) | ≥ 15 fps, ≤ 100 ms per frame; object found in 75% of frames; highlight within 10% of center in 90% |
| End to end (NFR-01) | highlight ≤ 10 s after the instruction, up to 10 sub-steps |
| Privacy (NFR-03) | RAM only, freed ≤ 2 s after coordinates return, nothing on disk |
| Setup (NFR-04) | ≤ 5 steps, < 5 minutes for a first-time user |
| Accessibility (NFR-05) | text contrast ≥ 7:1, every color cue paired with a non-color cue |

**Deliverables:** D1 Windows installer (`Firefly-Setup.exe`), D2 accessibility, no-input-injection
and privacy audit, D3 containerized vision pipeline, D4 latency/accuracy benchmark (30 screens and
objects), D5 large-print user guide (English + Spanish) and developer docs.

**Standards:** ISO/IEC/IEEE 29148 (requirements), ISO/IEC 29100 (privacy), ISO/IEC 25010 (quality).

## How it's built today

- **`backend/`** (Python): `POST /plan` and `POST /locate`. Runs locally on `127.0.0.1:8000`
  with real Gemini, about 5 s per call. Not deployed yet (#55).
- **`client-macos/`** (Swift): works end to end against the local backend, with the Lime theme.
  A supported platform since 2026-12-08, not just a prototype.
- **`client-windows/`** (C# WPF, .NET 8): widget, overlay, settings and grounding client.
  Still needs the Lime design port (#73).
- **`mock-frameworks/`**: canned JSON responses per `doc/api-contract.md`.
- No iOS, Android or AR code yet.

## How we work

- GitHub Flow with a protected `main`. Branches are `feature|fix|docs/<issue#>-name`.
- Every PR links an issue (`Closes #N`), gets 1 approval (2 for API contract changes) and is
  squash merged. Note any AI assistance in the PR.
- Commit subjects are imperative and under 50 characters.
- UI matches the Lime mockup exactly.

## Open questions

- **Pointer label:** show a short text label near the pointer, or stay pointer-only?
- **Multi-monitor:** capture each display and have the model return a screen index?
- **Endpoint names:** `/plan` and `/locate`, or versioned `/v1/...`? Update `api-contract.md` once decided.
- **Auth:** short-lived session tokens aren't in the API contract or SAM template yet.
- **Instruction pre-filter:** keep rule-based checks in front of MiniLM, or MiniLM only?
- **Scope:** move macOS (SYS-07) from "under evaluation" to in scope in the SDP?

> [!QUESTION]
> These need a team decision before the Windows client catches up. Add your take under the bullet.

## Next up

- Before CDR: Windows catch-up. #73 Mac design port, #56 step-completion hook, #43 typing
  steps, #75 recovery when the screen changes mid-step.
- Next semester: #54 real speech-to-text, #55 Lambda deploy, #59 and #60 model tiers.

> [!TIP]
> Pre-warm the Lambda when voice activity starts, so the cold start hides behind transcription.
> No always-on cost. Throttle to one warm call every few minutes.

## Recent changes

- **2026-12-08** · Tech stack replaced with the full per-platform list, plus a diagram of how
  the clients, the C++ core and AWS connect.
- **2026-12-08** · Added the tech stack and the SDP's scope, requirement targets, deliverables
  and standards. Mobile is decided (native Swift/Kotlin), so it left Open questions.
- **2026-12-08** · Shared context hub set up. This doc replaces scattered notes as the team's
  single source of project context.
