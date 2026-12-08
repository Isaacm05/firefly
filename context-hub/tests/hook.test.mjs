// End-to-end test of .firefly/context.mjs against a fake GitHub contents API.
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
const { merge3, blobSha } = await import(script);

function fakeHub(initial) {
  // stale: a {content, sha} the API serves instead of the real doc (GitHub's read cache).
  // anonLimited: anonymous API reads get 403, like GitHub's 60/hour limit.
  const doc = { content: initial, sha: blobSha(initial), puts: [], stale: null, anonLimited: false };
  const sha = blobSha;
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      if (req.method === "GET" && req.url === "/raw/x/y/b/D.md") return res.end(doc.content);
      if (!req.url.startsWith("/repos/x/y/contents/D.md")) { res.statusCode = 404; return res.end("{}"); }
      if (req.method === "GET") {
        assert.match(req.url, /ref=b/);
        if (doc.anonLimited && !req.headers.authorization) { res.statusCode = 403; return res.end("{}"); }
        const served = doc.stale || doc;
        return res.end(JSON.stringify({ content: Buffer.from(served.content).toString("base64"), sha: served.sha }));
      }
      if (req.headers.authorization !== "Bearer k") { res.statusCode = 401; return res.end("{}"); }
      const b = JSON.parse(body);
      if (b.sha !== doc.sha) { res.statusCode = 409; return res.end("{}"); }
      assert.equal(b.branch, "b");
      doc.puts.push(b);
      doc.content = Buffer.from(b.content, "base64").toString("utf8");
      doc.sha = sha(doc.content);
      res.end(JSON.stringify({ content: { sha: doc.sha } }));
    });
  });
  return new Promise((r) => server.listen(0, () => r({ server, doc, sha, url: `http://127.0.0.1:${server.address().port}` })));
}

function repo(apiBase) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ff-repo-"));
  execFileSync("git", ["init", "-q"], { cwd: dir });
  fs.mkdirSync(path.join(dir, ".firefly"));
  fs.writeFileSync(path.join(dir, ".firefly/config.json"), JSON.stringify({ apiBase, rawBase: `${apiBase}/raw`, repo: "x/y", branch: "b", docPath: "D.md" }));
  return dir;
}

// Async on purpose: the fake hub runs in this process and must keep serving.
function run(dir, mode, agent, input, env = {}) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [script, mode, agent], {
      env: { ...process.env, GH_TOKEN: "", GITHUB_TOKEN: "", FIREFLY_GITHUB_TOKEN: "k", FIREFLY_NAME: "Tester", HOME: dir, GIT_TERMINAL_PROMPT: "0", PATH: "/usr/bin:/bin", ...env },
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
  assert.match(hub.doc.puts[0].message, /Tester/);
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

test("without a GitHub login, edits stay local and the agent is told once", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "claude", {});
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC + "- local\n");
  const out = JSON.parse(await run(dir, "stop", "claude", {}, { FIREFLY_GITHUB_TOKEN: "" }));
  assert.match(out.reason, /not synced/);
  assert.equal(hub.doc.content, DOC);
  hub.server.close();
});

test("a stale read right after our own push is not mistaken for a teammate's edit", async () => {
  const hub = await fakeHub(DOC);
  const dir = repo(hub.url);
  await run(dir, "start", "claude", {});
  const before = { content: hub.doc.content, sha: hub.doc.sha };
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC.replace("- A\n", "- A\n- B\n"));
  await run(dir, "stop", "claude", { stop_hook_active: true });
  hub.doc.stale = before; // GitHub keeps serving the pre-push copy for a while
  fs.writeFileSync(path.join(dir, ".firefly/shared-context.md"), DOC.replace("- A\n", "- A\n- B\n- C\n"));
  await run(dir, "stop", "claude", { stop_hook_active: true, session_id: "s2" });
  assert.doesNotMatch(fs.readFileSync(path.join(dir, ".firefly/shared-context.md"), "utf8"), /<<<<<<</);
  assert.match(hub.doc.content, /- B\n- C\n/);
  assert.equal(hub.doc.puts.length, 2);
  hub.server.close();
});

test("reads still work when anonymous API reads are rate limited", async () => {
  const hub = await fakeHub(DOC);
  hub.doc.anonLimited = true;
  const dir = repo(hub.url);
  // With a login: authenticated API read.
  assert.match(await run(dir, "start", "claude", {}), /## Decisions/);
  // Without one: falls back to raw.githubusercontent.com.
  fs.rmSync(path.join(dir, ".firefly/cache"), { recursive: true, force: true });
  fs.rmSync(path.join(dir, ".firefly/shared-context.md"));
  assert.match(await run(dir, "start", "claude", {}, { FIREFLY_GITHUB_TOKEN: "" }), /## Decisions/);
  hub.server.close();
});

test("merge3 combines non-overlapping edits", () => {
  const r = merge3("A\nb\nc\nd\ne\n", "a\nb\nc\nd\ne\n", "a\nb\nc\nd\nE\n");
  assert.equal(r.conflicts, 0);
  assert.equal(r.text, "A\nb\nc\nd\nE\n");
});
