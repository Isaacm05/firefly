# Firefly context hub

One shared, human-readable doc of team context that every AI coding agent on the team reads
when a session opens and adds to when it stops. Teammates read and edit the same doc on a
Lime-themed website.

```
 teammate's agent (Claude Code / Codex / Antigravity)
   on open  -> .firefly/context.mjs start  -> pulls the doc into .firefly/shared-context.md
   on stop  -> .firefly/context.mjs stop   -> nudges the agent to update it, then merges + pushes
                         |
                         v
   context hub (this folder, on Netlify)  <->  SHARED_CONTEXT.md on the `shared-context` branch
                         ^
   teammates on the website: read, edit, see history
```

- **Where the doc lives:** `SHARED_CONTEXT.md` on the `shared-context` branch. Not on `main`,
  so `main`'s PR rules stay intact. Every save is a commit, so GitHub keeps the full history.
- **Conflicts:** saves include the version they started from. The hook 3-way merges with
  `git merge-file`; if two people changed the same lines, the agent is asked to resolve the
  markers. The website refuses a stale save and asks you to reload.
- **Access:** anyone can read (the repo is public). Writing needs the team key.

## One-time setup

1. **Create the doc branch** (from the repo root):
   ```bash
   git switch --orphan shared-context
   git show feature/shared-context-hub:context-hub/seed/SHARED_CONTEXT.md > SHARED_CONTEXT.md
   git add SHARED_CONTEXT.md && git commit -m "Seed shared context doc"
   git push -u origin shared-context && git switch main
   ```
2. **Make a GitHub token** for the hub: a fine-grained token with *Contents: read and write* on
   `Isaacm05/firefly` only.
3. **Deploy to Netlify:** new site from this repo, base directory `context-hub`. Set
   environment variables `GITHUB_TOKEN` (step 2) and `TEAM_PASSCODE` (any shared phrase).
   Optional: `GITHUB_REPO`, `GITHUB_BRANCH`, `DOC_PATH` (defaults: `Isaacm05/firefly`,
   `shared-context`, `SHARED_CONTEXT.md`).
4. **Put the site URL** in `.firefly/config.json` as `hubUrl` (one-line PR).

## Check it works in a real session

After setup, open Claude Code (or Codex / Antigravity) in the repo and ask *"What's in the
shared context?"* It should answer from the doc without reading any file. Then ask it to note
something under Open questions and end the turn: the change shows up on the website within
about 20 seconds.

## Writing in the doc

- Each `## ` heading is a section with its own ✎ button on the website, so teammates editing
  different sections never collide. **Search** with `/`. Hover a heading and click `#` to copy a
  link straight to it.
- Callouts use GitHub's alert syntax, so the raw file reads well on GitHub too:
  ```markdown
  > [!DECISION]
  > We stay on AWS Lambda, not Cloudflare Workers.
  ```
  Kinds: `DECISION`, `QUESTION`, `WARNING`, `NOTE`, `TIP`, `IMPORTANT`.

## Each teammate, once

- Save the team key: `mkdir -p ~/.firefly && echo 'THE-KEY' > ~/.firefly/key`
  (or set `FIREFLY_CONTEXT_KEY`). Without it, the doc is still read on open; edits just stay local.
- **Codex:** run `/hooks` once and trust the two Firefly hooks (Codex asks before running
  project hooks, and again whenever they change).
- **Claude Code and Antigravity:** nothing to do; hooks load from `.claude/settings.json` and
  `.agents/hooks.json`.
- Needs Node 18+ and git on your `PATH`.

## Develop

```bash
cd context-hub
npm test                   # hook + API tests, no network
npx netlify dev            # site + function locally
```
