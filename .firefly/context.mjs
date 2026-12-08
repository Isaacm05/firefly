#!/usr/bin/env node
/**
 * Firefly shared context sync, used as a session hook by Claude Code, Codex and Antigravity.
 *
 *   node .firefly/context.mjs start <claude|codex|agy>   on session open: pull the team doc
 *   node .firefly/context.mjs stop  <claude|codex|agy>   on stop: nudge the agent, then push edits
 *
 * The live doc is SHARED_CONTEXT.md on the `shared-context` branch (not main, so main's PR
 * rules stay intact). Agents read and edit a local copy at .firefly/shared-context.md. On stop,
 * local edits are 3-way merged with whatever teammates saved meanwhile (git merge-file) and
 * committed through the GitHub API as you. The token comes from the GitHub login already on
 * this machine: FIREFLY_GITHUB_TOKEN, GH_TOKEN, `gh auth token`, or git's credential helper.
 * Without one, edits stay local and the agent is told once.
 *
 * The hook never fails a session: on any network or git error it lets the agent carry on.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import crypto from "node:crypto";

const NUDGE_EVERY_MS = 30 * 60 * 1000;
const [, , mode, agent = "claude"] = process.argv;

const NUDGE =
  "Before you finish: the team shares project context in .firefly/shared-context.md (it syncs " +
  "to the Firefly context website and every teammate's Claude Code, Codex and Antigravity). If " +
  "this session decided, learned or changed something a teammate should know, edit that file " +
  "now: update the right section in place, keep it short and readable for humans (headings, " +
  "bullets, no raw dumps; '> [!DECISION]' / '> [!QUESTION]' / '> [!WARNING]' callouts for anything that " +
  "must stand out), and add one line under '## Recent changes' with today's date. " +
  "Nothing worth sharing? Say so and finish.";

function readStdin() {
  try {
    return JSON.parse(fs.readFileSync(0, "utf8") || "{}");
  } catch {
    return {};
  }
}

function repoRoot(input) {
  const cwd = (Array.isArray(input.workspacePaths) && input.workspacePaths[0]) || input.cwd || process.cwd();
  try {
    return execFileSync("git", ["rev-parse", "--show-toplevel"], { cwd, stdio: ["ignore", "pipe", "ignore"] })
      .toString()
      .trim();
  } catch {
    return cwd;
  }
}

function readJson(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return fallback;
  }
}

function readText(file) {
  try {
    return fs.readFileSync(file, "utf8");
  } catch {
    return null;
  }
}

let cachedToken;
/** A GitHub token from whatever login this machine already has. */
export function githubToken() {
  if (cachedToken !== undefined) return cachedToken;
  const quiet = { stdio: ["pipe", "pipe", "ignore"], timeout: 5000 };
  cachedToken = process.env.FIREFLY_GITHUB_TOKEN || process.env.GH_TOKEN || process.env.GITHUB_TOKEN || "";
  if (!cachedToken) {
    try {
      cachedToken = execFileSync("gh", ["auth", "token"], quiet).toString().trim();
    } catch {
      /* gh not installed or not logged in */
    }
  }
  if (!cachedToken) {
    try {
      const out = execFileSync("git", ["credential", "fill"], {
        ...quiet,
        input: "protocol=https\nhost=github.com\n\n",
        env: { ...process.env, GIT_TERMINAL_PROMPT: "0" },
      }).toString();
      cachedToken = (out.match(/^password=(.*)$/m) || [])[1] || "";
    } catch {
      /* no stored git credentials */
    }
  }
  return cachedToken;
}

function authorName(root) {
  if (process.env.FIREFLY_NAME) return process.env.FIREFLY_NAME;
  try {
    return execFileSync("git", ["config", "user.name"], { cwd: root }).toString().trim() || os.userInfo().username;
  } catch {
    return os.userInfo().username;
  }
}

function contentsUrl(cfg) {
  const api = (cfg.apiBase || "https://api.github.com").replace(/\/$/, "");
  return `${api}/repos/${cfg.repo}/contents/${cfg.docPath}`;
}

function ghHeaders(withToken) {
  const h = { accept: "application/vnd.github+json", "user-agent": "firefly-context", "x-github-api-version": "2022-11-28" };
  const token = withToken && githubToken();
  if (token) h.authorization = `Bearer ${token}`;
  return h;
}

/** The sha GitHub's contents API reports for a file: git's blob hash. */
export function blobSha(text) {
  const bytes = Buffer.from(text, "utf8");
  return crypto.createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
}

/**
 * Read the doc. Anonymous API reads share GitHub's 60/hour per IP with every tab and session on
 * the network, so read with this machine's GitHub login first (5,000/hour), then anonymously,
 * then from raw.githubusercontent.com (no hourly limit, but cached for a few minutes).
 */
async function fetchRemote(cfg) {
  const url = `${contentsUrl(cfg)}?ref=${encodeURIComponent(cfg.branch)}`;
  for (const withToken of githubToken() ? [true, false] : [false]) {
    const res = await fetch(url, { headers: ghHeaders(withToken), signal: AbortSignal.timeout(8000) }).catch(() => null);
    if (res?.ok) {
      const data = await res.json();
      return { content: Buffer.from(data.content, "base64").toString("utf8"), sha: data.sha };
    }
  }
  const raw = (cfg.rawBase || "https://raw.githubusercontent.com").replace(/\/$/, "");
  const res = await fetch(`${raw}/${cfg.repo}/${cfg.branch}/${cfg.docPath}`, { signal: AbortSignal.timeout(8000) });
  if (!res.ok) throw new Error(`GitHub read failed: ${res.status}`);
  const content = await res.text();
  return { content, sha: blobSha(content) };
}

/**
 * GitHub serves reads cached for up to a few minutes, so right after this machine pushes, a read
 * can still return the version from before the push. Treat that as our own push, not as a
 * teammate reverting it (which would otherwise produce bogus conflict markers).
 */
const STALE_AFTER_PUSH_MS = 10 * 60 * 1000;
function unstale(p, remote) {
  const meta = readJson(p.meta, {});
  const base = readText(p.base);
  if (meta.prevSha && remote.sha === meta.prevSha && Date.now() - (meta.pushedAt || 0) < STALE_AFTER_PUSH_MS && base !== null) {
    return { content: base, sha: meta.sha };
  }
  return remote;
}

async function pushRemote(cfg, { content, sha, author }) {
  const res = await fetch(contentsUrl(cfg), {
    method: "PUT",
    headers: { ...ghHeaders(true), "content-type": "application/json" },
    body: JSON.stringify({
      message: `Update shared context from ${author}'s agent session`,
      content: Buffer.from(content, "utf8").toString("base64"),
      sha,
      branch: cfg.branch,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (res.status === 409 || res.status === 422) return { conflict: true };
  if (!res.ok) throw new Error(`GitHub write failed: ${res.status}`);
  const data = await res.json();
  return { sha: data.content.sha };
}

/** 3-way merge with git. Returns { text, conflicts }. */
export function merge3(ours, base, theirs, tmpDir = os.tmpdir()) {
  const dir = fs.mkdtempSync(path.join(tmpDir, "firefly-merge-"));
  const files = ["ours", "base", "theirs"].map((n) => path.join(dir, n));
  [ours, base, theirs].forEach((t, i) => fs.writeFileSync(files[i], t));
  try {
    const text = execFileSync("git", ["merge-file", "-p", "-L", "yours", "-L", "base", "-L", "teammate", ...files]).toString();
    return { text, conflicts: 0 };
  } catch (err) {
    if (typeof err.status === "number" && err.status > 0 && err.stdout) {
      return { text: err.stdout.toString(), conflicts: err.status };
    }
    throw err;
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function paths(root) {
  const dir = path.join(root, ".firefly");
  return {
    dir,
    local: path.join(dir, "shared-context.md"),
    base: path.join(dir, "cache", "base.md"),
    meta: path.join(dir, "cache", "base.json"),
    markers: path.join(dir, "cache", "markers"),
  };
}

function saveBase(p, content, sha, pushed) {
  const { prevSha, pushedAt } = pushed || readJson(p.meta, {});
  fs.mkdirSync(path.dirname(p.base), { recursive: true });
  fs.writeFileSync(p.base, content);
  fs.writeFileSync(p.meta, JSON.stringify({ sha, pulledAt: new Date().toISOString(), prevSha, pushedAt }));
}

/** Once per `everyMs` per session and kind. Returns true if this call may act. */
function throttle(p, sessionId, kind, everyMs) {
  const marker = path.join(p.markers, `${kind}-${String(sessionId || "unknown").replace(/[^\w-]/g, "_")}`);
  try {
    if (Date.now() - fs.statSync(marker).mtimeMs < everyMs) return false;
  } catch {
    /* first time this session */
  }
  fs.mkdirSync(p.markers, { recursive: true });
  fs.writeFileSync(marker, "");
  return true;
}

// ---- Output in each agent's own hook format ----

function emitContext(text) {
  if (agent === "agy") {
    process.stdout.write(JSON.stringify({ injectSteps: [{ systemMessage: { systemMessage: text } }] }));
  } else {
    process.stdout.write(text); // Claude Code and Codex add SessionStart stdout to the context
  }
}

function emitAllowStop() {
  if (agent === "agy") process.stdout.write("{}");
}

function emitBlockStop(reason) {
  const decision = agent === "agy" ? "continue" : "block";
  process.stdout.write(JSON.stringify({ decision, reason }));
}

// ---- Commands ----

async function start(input) {
  const root = repoRoot(input);
  const cfg = readJson(path.join(root, ".firefly", "config.json"), {});
  const p = paths(root);
  let doc = readText(p.local);
  try {
    const remote = unstale(p, await fetchRemote(cfg));
    const base = readText(p.base);
    if (doc !== null && base !== null && doc !== base) {
      // Unsynced edits from an earlier session: keep them, fold in teammates' changes.
      doc = merge3(doc, base, remote.content).text;
    } else {
      doc = remote.content;
    }
    fs.mkdirSync(p.dir, { recursive: true });
    fs.writeFileSync(p.local, doc);
    saveBase(p, remote.content, remote.sha);
  } catch (err) {
    if (doc === null) return emitAllowStop();
    doc = `> Note: could not refresh shared context (${err.message}); showing the last local copy.\n\n${doc}`;
  }
  emitContext(
    `# Firefly shared team context\n` +
      `Live copy at .firefly/shared-context.md` +
      (cfg.siteUrl ? `, readable at ${cfg.siteUrl}` : "") +
      `. Edit that file to share decisions with the team.\n\n${doc}`,
  );
}

async function stop(input) {
  const root = repoRoot(input);
  const cfg = readJson(path.join(root, ".firefly", "config.json"), {});
  const p = paths(root);
  const sessionId = input.session_id || input.conversationId;
  const continued = Boolean(input.stop_hook_active || input.continuationActive);
  const local = readText(p.local);
  const base = readText(p.base);
  const meta = readJson(p.meta, {});
  if (local === null || base === null) return emitAllowStop();

  if (local === base) {
    if (!continued && throttle(p, sessionId, "nudge", NUDGE_EVERY_MS)) return emitBlockStop(NUDGE);
    return emitAllowStop();
  }

  if (/^<{7} yours$/m.test(local)) {
    if (continued) return emitAllowStop();
    return emitBlockStop(
      "A teammate changed the same part of .firefly/shared-context.md. Resolve the <<<<<<< yours / " +
        ">>>>>>> teammate markers in that file (keep both points where they don't clash), then finish.",
    );
  }

  if (!githubToken()) {
    if (!continued && throttle(p, sessionId, "nokey", 24 * 60 * 60 * 1000)) {
      return emitBlockStop(
        "Shared context edits are saved locally but not synced: this machine has no GitHub login the " +
          "hook can use. Tell the user in one line to run `gh auth login` (or set FIREFLY_GITHUB_TOKEN), " +
          "then finish.",
      );
    }
    return emitAllowStop();
  }

  try {
    for (let attempt = 0; attempt < 3; attempt++) {
      const remote = unstale(p, await fetchRemote(cfg));
      let next = local;
      if (remote.sha !== meta.sha) {
        const merged = merge3(local, base, remote.content);
        if (merged.conflicts) {
          fs.writeFileSync(p.local, merged.text);
          saveBase(p, remote.content, remote.sha);
          if (continued) return emitAllowStop();
          return emitBlockStop(
            "A teammate changed the same part of .firefly/shared-context.md. Resolve the <<<<<<< yours / " +
              ">>>>>>> teammate markers in that file, then finish.",
          );
        }
        next = merged.text;
      }
      const out = await pushRemote(cfg, { content: next, sha: remote.sha, author: authorName(root) });
      if (out.conflict) continue;
      fs.writeFileSync(p.local, next);
      saveBase(p, next, out.sha, { prevSha: remote.sha, pushedAt: Date.now() });
      return emitAllowStop();
    }
  } catch (err) {
    process.stderr.write(`firefly-context: sync skipped (${err.message})\n`);
  }
  return emitAllowStop();
}

const isMain = import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith("context.mjs");
if (isMain && (mode === "start" || mode === "stop")) {
  const input = readStdin();
  (mode === "start" ? start : stop)(input).catch((err) => {
    process.stderr.write(`firefly-context: ${err.message}\n`);
    emitAllowStop();
  });
}
