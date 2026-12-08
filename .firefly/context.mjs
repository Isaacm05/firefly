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
 * pushed through the context hub. Pushing needs the team key in FIREFLY_CONTEXT_KEY or in
 * ~/.firefly/key. Without it, edits stay local and the agent is told once.
 *
 * The hook never fails a session: on any network or git error it lets the agent carry on.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";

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

function teamKey() {
  return process.env.FIREFLY_CONTEXT_KEY || (readText(path.join(os.homedir(), ".firefly", "key")) || "").trim();
}

function authorName(root) {
  if (process.env.FIREFLY_NAME) return process.env.FIREFLY_NAME;
  try {
    return execFileSync("git", ["config", "user.name"], { cwd: root }).toString().trim() || os.userInfo().username;
  } catch {
    return os.userInfo().username;
  }
}

async function fetchRemote(cfg) {
  if (cfg.hubUrl) {
    const res = await fetch(`${cfg.hubUrl.replace(/\/$/, "")}/api/doc`, { signal: AbortSignal.timeout(8000) });
    if (res.ok) return res.json();
  }
  // Fallback: read straight from GitHub (public repo, no token needed).
  const url = `https://api.github.com/repos/${cfg.repo}/contents/${cfg.docPath}?ref=${cfg.branch}`;
  const res = await fetch(url, {
    headers: { accept: "application/vnd.github+json", "user-agent": "firefly-context" },
    signal: AbortSignal.timeout(8000),
  });
  if (!res.ok) throw new Error(`GitHub read failed: ${res.status}`);
  const data = await res.json();
  return { content: Buffer.from(data.content, "base64").toString("utf8"), sha: data.sha };
}

async function pushRemote(cfg, { content, sha, author }) {
  const res = await fetch(`${cfg.hubUrl.replace(/\/$/, "")}/api/doc`, {
    method: "PUT",
    headers: { "content-type": "application/json", "x-team-key": teamKey() },
    body: JSON.stringify({ content, sha, author, message: "Update from agent session" }),
    signal: AbortSignal.timeout(10000),
  });
  if (res.status === 409) return { conflict: true };
  if (!res.ok) throw new Error(`Hub write failed: ${res.status}`);
  return res.json();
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

function saveBase(p, content, sha) {
  fs.mkdirSync(path.dirname(p.base), { recursive: true });
  fs.writeFileSync(p.base, content);
  fs.writeFileSync(p.meta, JSON.stringify({ sha, pulledAt: new Date().toISOString() }));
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
    const remote = await fetchRemote(cfg);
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
      (cfg.hubUrl ? `, readable at ${cfg.hubUrl}` : "") +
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

  if (!cfg.hubUrl || !teamKey()) {
    if (!continued && throttle(p, sessionId, "nokey", 24 * 60 * 60 * 1000)) {
      return emitBlockStop(
        "Shared context edits are saved locally but not synced: set FIREFLY_CONTEXT_KEY (or put the " +
          "team key in ~/.firefly/key) and make sure hubUrl is set in .firefly/config.json. Tell the user " +
          "this in one line, then finish.",
      );
    }
    return emitAllowStop();
  }

  try {
    for (let attempt = 0; attempt < 3; attempt++) {
      const remote = await fetchRemote(cfg);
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
      saveBase(p, next, out.sha);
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
