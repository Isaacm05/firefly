# Firefly context hub

One shared, human-readable doc of team context that every AI coding agent on the team reads
when a session opens and adds to when it stops. Teammates read and edit the same doc on a
Lime-themed website.

**Live site:** https://isaacm05.github.io/firefly/

```
 teammate's agent (Claude Code / Codex / Antigravity)
   on open  -> .firefly/context.mjs start  -> pulls the doc into .firefly/shared-context.md
   on stop  -> .firefly/context.mjs stop   -> nudges the agent to update it, then merges + commits
                         |                    (GitHub API, as you, with your existing gh/git login)
                         v
          SHARED_CONTEXT.md on the `shared-context` branch
                         ^
   context site (context-hub/site on GitHub Pages): read, search, edit, see history
```

- **Where the doc lives:** `SHARED_CONTEXT.md` on the `shared-context` branch. Not on `main`,
  so `main`'s PR rules stay intact. Every save is a commit by the person who made it, so
  GitHub keeps the full history.
- **No server, no shared secret.** The site is static files on GitHub Pages. It reads the doc
  through GitHub's public API, and saves with the editor's own GitHub token (kept only in
  their browser). The hooks use the GitHub login already on each laptop.
- **Conflicts:** saves include the version they started from. The hook 3-way merges with
  `git merge-file`; if two people changed the same lines, the agent is asked to resolve the
  markers. The website refuses a stale save and asks you to reload.

## One-time setup (after this merges)

1. **Create the doc branch** from the repo root (stash any uncommitted work first):
   ```bash
   git fetch origin
   git switch --orphan shared-context
   git show origin/main:context-hub/seed/SHARED_CONTEXT.md > SHARED_CONTEXT.md
   git add SHARED_CONTEXT.md && git commit -m "Seed shared context doc"
   git push -u origin shared-context && git switch main
   ```
2. **Turn on Pages:** repo Settings → Pages → Source: **GitHub Actions**. Then run the
   "Context hub site" workflow once from the Actions tab (later it runs whenever
   `context-hub/site/` changes on `main`).

## Each teammate, once

- **Hooks:** be logged in to GitHub on your laptop, which you already are if you can push:
  `gh auth login`, or HTTPS git credentials in your keychain. Or set `FIREFLY_GITHUB_TOKEN`.
  Without a login, the doc is still read on open; your edits just stay local.
- **Codex:** run `/hooks` once and trust the two Firefly hooks (Codex asks before running
  project hooks, and again whenever they change).
- **Claude Code and Antigravity:** nothing to do; hooks load from `.claude/settings.json` and
  `.agents/hooks.json`.
- **Editing on the site:** click ✎ and paste a GitHub token once. The sign-in box links to a
  classic token with only `public_repo` ticked. That scope can write to every public repo you
  have access to, so give it an expiry. Or skip it and use "Edit on GitHub instead" in the
  sidebar.
- Needs Node 18+ and git on your `PATH`.

## Check it works in a real session

After setup, open Claude Code (or Codex / Antigravity) in the repo and ask *"What's in the
shared context?"* It should answer from the doc without reading any file. Then ask it to note
something under Open questions and end the turn: the change shows up on the website within
about 30 seconds.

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

## Develop

```bash
cd context-hub
npm test                          # hook tests, no network
python3 -m http.server -d site    # site locally at http://localhost:8000 (reads the live doc)
```
