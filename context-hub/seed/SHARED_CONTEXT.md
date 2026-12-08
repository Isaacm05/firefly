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

## How it's built today

- **`backend/`** (Python): `POST /plan` and `POST /locate`. Runs locally on `127.0.0.1:8000`
  with real Gemini, about 5 s per call. Not deployed yet (#55).
- **`client-macos/`** (Swift): works end to end against the local backend, with the Lime theme.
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
- **Mobile client:** native Swift/Kotlin (new stack) vs React Native or Flutter (older notes).
- **Auth:** short-lived session tokens aren't in the API contract or SAM template yet.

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

- **2026-12-08** · Shared context hub set up. This doc replaces scattered notes as the team's
  single source of project context.
