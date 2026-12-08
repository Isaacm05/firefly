// Tests for the hub's Netlify function with GitHub mocked out.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import handler from "../netlify/functions/doc.mjs";

let store;
beforeEach(() => {
  process.env.GITHUB_TOKEN = "t";
  process.env.TEAM_PASSCODE = "secret";
  store = { content: "# Doc\n", sha: "s1", puts: [] };
  globalThis.fetch = async (url, opts = {}) => {
    if (!opts.method || opts.method === "GET") {
      return new Response(JSON.stringify({ content: Buffer.from(store.content).toString("base64"), sha: store.sha }));
    }
    const body = JSON.parse(opts.body);
    if (body.sha !== store.sha) return new Response("{}", { status: 409 });
    store.puts.push(body);
    store.content = Buffer.from(body.content, "base64").toString();
    store.sha = "s" + (store.puts.length + 1);
    return new Response(JSON.stringify({ content: { sha: store.sha } }));
  };
});

const req = (method, body, key) =>
  new Request("https://hub.test/api/doc", {
    method,
    headers: key ? { "x-team-key": key } : {},
    body: body ? JSON.stringify(body) : undefined,
  });

test("anyone can read", async () => {
  const res = await handler(req("GET"));
  const data = await res.json();
  assert.equal(data.content, "# Doc\n");
  assert.match(data.historyUrl, /Isaacm05\/firefly\/commits\/shared-context\/SHARED_CONTEXT.md/);
});

test("writing needs the team key", async () => {
  const res = await handler(req("PUT", { content: "x", sha: "s1" }, "wrong"));
  assert.equal(res.status, 401);
});

test("save commits to the shared-context branch", async () => {
  const res = await handler(req("PUT", { content: "# New\n", sha: "s1", author: "Isaac" }, "secret"));
  assert.equal(res.status, 200);
  assert.equal(store.content, "# New\n");
  assert.equal(store.puts[0].branch, "shared-context");
  assert.match(store.puts[0].message, /Isaac/);
});

test("stale save is refused instead of overwriting", async () => {
  const res = await handler(req("PUT", { content: "# Old\n", sha: "stale" }, "secret"));
  assert.equal(res.status, 409);
});
