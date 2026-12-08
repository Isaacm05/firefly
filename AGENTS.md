# Firefly

Read `CLAUDE.md` for this repo's conventions and architecture. It applies to every AI coding
agent (Codex, Antigravity, Claude Code), not only Claude.

Team-wide shared context (decisions, open questions, recent changes) lives in
`.firefly/shared-context.md`. A session-start hook refreshes it from the team doc and a stop
hook syncs your edits back. When a session decides or learns something a teammate should
know, update that file: edit the right section in place, keep it readable for humans, and add
one dated line under `## Recent changes`.
