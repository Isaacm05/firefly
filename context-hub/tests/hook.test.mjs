// End-to-end test of .firefly/context.mjs against a fake context hub.
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";
import { execFileSync, spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const script = path.resolve(here, "../../.firefly/context.mjs");
const { merge3 } = await import(script);

function fakeHub(initial) {
  const doc = { content: initial, sha: sha(initial) };
  function sha(t) { return crypto.createHash("sha1").update(t).digest("hex"); }
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      if (req.method === "GET") return res.end(JSON.stringify(doc));
      if (req.headers["x-team-key"] !== "k") { res.statusCode = 401; return res.end("{}"); }
      const b = JSON.parse(body);
      if (b.sha !== doc.sha) { res.statusCode = 409; return res.end("{}"); }
      doc.content = b.content; doc.sha = sha(b.content);
      res.end(JSON.stringify({ sha: doc.sha }));
    });
  });
  return new Promise((r) => server.listen(0, () => r({ server, doc, sha, url: `http://127.0.0.1:${server.address().port}` })));
}

function repo(hubUrl) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ff-repo-"));
  execFileSync("git", ["init", "-q"], { cwd: dir });
  fs.mkdirSync(path.join(dir, ".firefly"));
  fs.writeFileSync(path.join(dir, ".firefly/config.json"), JSON.stringify({ hubUrl, repo: "x/y", branch: "b", docPath: "D.md" }));
  return dir;
}

// Async on purpose: the fake hub runs in this process and must keep serving.
function run(dir, mode, agent, input, env = {}) {
  return new Promise((resolve) => {
    const child = spawn("node", [script, mode, agent], {
      env: { ...process.env, FIREFLY_CONTEXT_KEY: "k", FIREFLY_NAME: "Tester", HOME: dir, ...env },
    });
    let out = "";
    child.stdout.on("data", (c) => (out += c));
    child.on("close", () => resolve(out));
    child.stdin.end(JSON.stringify({ cwd: dir, session_id: "s1", ...input }));
  });
}

const DOC = "# Firefly\n\n## Decisions\n\n- A\n\n## Open questions\n\n- Q1\n\n## Recent changes\n\n- start\n";

test("start injects the doc for each agent format", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  assert.match(await run(dir, "start", "claude", {}), /## Decisions/);
  const agy = JSON.parse(await run(dir, "start", "agy", { workspacePaths: [dir] }));
  assert.match(agy.injectSteps[0].systemMessage.systemMessage, /## Decisions/);
  assert.equal(fs.readFileSync(path.join(dir, ".firefly/shared-context.md"), "utf8"), DOC);
  hub.server.close();
});

test("stop nudges once, then pushes edits", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "claude", {});
  const nudge = JSON.parse(await run(dir, "stop", "claude", {}));
  assert.equal(nudge.decision, "block");
  assert.equal(await run(dir, "stop", "claude", {}), "", "second stop within 30 min does not nudge again");

  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC.replace("- A\n", "- A\n- B\n"));
  assert.equal(await run(dir, "stop", "claude", { stop_hook_active: true }), "");
  assert.match(hub.doc.content, /- B\n/);
  hub.server.close();
});

test("stop merges a teammate's change instead of overwriting it", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "codex", {});
  // Teammate edits another section on the website meanwhile.
  hub.doc.content = DOC.replace("- Q1\n", "- Q1\n- Q2\n");
  hub.doc.sha = hub.sha(hub.doc.content);
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC.replace("- A\n", "- A\n- B\n"));
  await run(dir, "stop", "codex", { stop_hook_active: true });
  assert.match(hub.doc.content, /- B\n/);
  assert.match(hub.doc.content, /- Q2\n/);
  hub.server.close();
});

test("conflicting edits ask the agent to resolve markers", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "agy", { workspacePaths: [dir] });
  hub.doc.content = DOC.replace("- A\n", "- A (teammate)\n");
  hub.doc.sha = hub.sha(hub.doc.content);
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC.replace("- A\n", "- A (mine)\n"));
  const out = JSON.parse(await run(dir, "stop", "agy", { workspacePaths: [dir], conversationId: "c1" }));
  assert.equal(out.decision, "continue");
  assert.match(fs.readFileSync(path.join(dir, ".firefly/shared-context.md"), "utf8"), /<<<<<<< yours/);
  assert.match(hub.doc.content, /teammate\)/, "remote untouched until resolved");
  hub.server.close();
});

test("without a team key, edits stay local and the agent is told once", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "claude", {});
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC + "- local\n");
  const out = JSON.parse(await run(dir, "stop", "claude", {}, { FIREFLY_CONTEXT_KEY: "" }));
  assert.match(out.reason, /not synced/);
  assert.equal(hub.doc.content, DOC);
  hub.server.close();
});

test("merge3 combines non-overlapping edits", () => {
  const r = merge3("A\nb\nc\nd\ne\n", "a\nb\nc\nd\ne\n", "a\nb\nc\nd\nE\n");
  assert.equal(r.conflicts, 0);
  assert.equal(r.text, "A\nb\nc\nd\nE\n");
});
