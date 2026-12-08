// Firefly shared context API.
//   GET  /api/doc            -> { content, sha, historyUrl }   (?raw=1 returns plain Markdown)
//   PUT  /api/doc            <- { content, sha, author, message }  full save from the website
// Reading is public (the repo is public). Writing needs the header  x-team-key: <TEAM_PASSCODE>.
// Every save is a commit to the shared-context branch, so history lives in git and main's
// PR rules are untouched.

const GH = "https://api.github.com";

export function env(name, fallback) {
  const v = process.env[name];
  if (v === undefined || v === "") {
    if (fallback !== undefined) return fallback;
    throw new Error(`Missing environment variable ${name}`);
  }
  return v;
}

function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

function ghHeaders() {
  return {
    authorization: `Bearer ${env("GITHUB_TOKEN")}`,
    accept: "application/vnd.github+json",
    "x-github-api-version": "2022-11-28",
    "user-agent": "firefly-context",
  };
}

function fileUrl() {
  const repo = env("GITHUB_REPO", "Isaacm05/firefly");
  const path = env("DOC_PATH", "SHARED_CONTEXT.md");
  return `${GH}/repos/${repo}/contents/${encodeURI(path)}`;
}

async function readDoc() {
  const branch = env("GITHUB_BRANCH", "shared-context");
  const res = await fetch(`${fileUrl()}?ref=${encodeURIComponent(branch)}`, { headers: ghHeaders() });
  if (!res.ok) throw new Error(`GitHub read failed: ${res.status}`);
  const data = await res.json();
  const content = Buffer.from(data.content, "base64").toString("utf8");
  return { content, sha: data.sha };
}

async function writeDoc({ content, sha, message, author }) {
  const res = await fetch(fileUrl(), {
    method: "PUT",
    headers: ghHeaders(),
    body: JSON.stringify({
      message: `${message || "Update shared context"} (${author || "unknown"})`,
      content: Buffer.from(content, "utf8").toString("base64"),
      sha,
      branch: env("GITHUB_BRANCH", "shared-context"),
    }),
  });
  if (res.status === 409 || res.status === 422) return { conflict: true };
  if (!res.ok) throw new Error(`GitHub write failed: ${res.status}`);
  const data = await res.json();
  return { sha: data.content.sha };
}

export function authorized(req) {
  const key = req.headers.get("x-team-key") || "";
  const expected = env("TEAM_PASSCODE");
  if (key.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < key.length; i++) diff |= key.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

export default async function handler(req) {
  try {
    const url = new URL(req.url);

    if (req.method === "GET") {
      const doc = await readDoc();
      if (url.searchParams.get("raw")) {
        return new Response(doc.content, {
          headers: { "content-type": "text/markdown; charset=utf-8", "cache-control": "no-store" },
        });
      }
      const repo = env("GITHUB_REPO", "Isaacm05/firefly");
      const path = env("DOC_PATH", "SHARED_CONTEXT.md");
      const branch = env("GITHUB_BRANCH", "shared-context");
      return json(200, { ...doc, historyUrl: `https://github.com/${repo}/commits/${branch}/${path}` });
    }

    if (!authorized(req)) return json(401, { error: "Wrong or missing team key" });
    const body = await req.json().catch(() => ({}));
    const author = String(body.author || "someone").slice(0, 60);

    if (req.method === "PUT") {
      if (typeof body.content !== "string" || !body.sha) return json(400, { error: "content and sha are required" });
      const out = await writeDoc({ content: body.content, sha: body.sha, message: body.message, author });
      if (out.conflict) return json(409, { error: "Someone else saved first. Reload to get their changes." });
      return json(200, out);
    }

    return json(405, { error: "Method not allowed" });
  } catch (err) {
    return json(500, { error: err.message });
  }
}
