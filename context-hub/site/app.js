const $ = (id) => document.getElementById(id);
// editing: null, or { start, end, original, label } — the line range of the doc being edited.
const state = { content: "", sha: null, etag: null, editing: null, pendingEdit: undefined };

// Each editor saves with their own GitHub token (kept in this browser only), so every
// edit is a commit by that person. Reading needs no token: the repo is public.
const CFG = window.FIREFLY_CONTEXT;
const GH = "https://api.github.com";
const creds = () => ({ token: localStorage.getItem("ff-gh-token"), login: localStorage.getItem("ff-gh-login") });
const slug = (t) => t.toLowerCase().replace(/[`*_]/g, "").trim().replace(/[^a-z0-9]+/g, "-").replace(/(^-|-$)/g, "") || "section";
const escapeHtml = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

/** Line ranges of each "## " section (headings inside code fences don't count). */
function sections(text) {
  const lines = text.split("\n");
  const out = [];
  let fence = false;
  lines.forEach((line, i) => {
    if (/^(```|~~~)/.test(line)) fence = !fence;
    const m = !fence && line.match(/^## (.+?)\s*#*\s*$/);
    if (m) {
      if (out.length) out[out.length - 1].end = i;
      out.push({ title: m[1], start: i, end: lines.length });
    }
  });
  return out.map((s) => ({ ...s, body: lines.slice(s.start, s.end).join("\n") }));
}

// Callouts: "> [!DECISION]", "> [!QUESTION]", "> [!WARNING]", "> [!NOTE]", "> [!TIP]".
// Same syntax GitHub uses for alerts, so the raw file still reads well on GitHub.
const CALLOUTS = { NOTE: "Note", TIP: "Tip", DECISION: "Decision", QUESTION: "Open question", WARNING: "Warning", IMPORTANT: "Important", CAUTION: "Caution" };

// ```mermaid blocks render as diagrams. Mermaid is ~3.5 MB, so it loads only when a diagram is
// on the page; the source stays plain text in the doc, so agents and GitHub can still read it.
const MERMAID = {
  src: "https://cdn.jsdelivr.net/npm/mermaid@11.17.2/dist/mermaid.min.js",
  integrity: "sha256-WB7X10vZBI0OOpE2OSfXLvIpQtdyJUayf3zCnjU5Drg=",
};
let mermaidReady;
function loadMermaid() {
  mermaidReady ??= new Promise((resolve, reject) => {
    const s = document.createElement("script");
    Object.assign(s, { src: MERMAID.src, integrity: MERMAID.integrity, crossOrigin: "anonymous" });
    s.onload = () => {
      const dark = matchMedia("(prefers-color-scheme: dark)").matches;
      window.mermaid.initialize({
        startOnLoad: false,
        securityLevel: "strict",
        fontSize: 15,
        theme: dark ? "dark" : "base",
        themeVariables: dark
          ? { primaryColor: "#202020", primaryBorderColor: "#C8F03C", lineColor: "#C8F03C", clusterBkg: "#171717", clusterBorder: "rgba(255,255,255,0.18)" }
          : { primaryColor: "#FFFFFF", primaryBorderColor: "#3AA83A", lineColor: "#3AA83A", clusterBkg: "#F3F3F0", clusterBorder: "rgba(0,0,0,0.15)" },
      });
      resolve(window.mermaid);
    };
    s.onerror = () => reject(new Error("Couldn't load the diagram library"));
    document.head.appendChild(s);
  });
  return mermaidReady;
}

function renderDiagrams(target) {
  const blocks = [...target.querySelectorAll("pre > code.language-mermaid")];
  if (!blocks.length) return;
  const nodes = blocks.map((code) => {
    const div = document.createElement("div");
    div.className = "mermaid";
    div.textContent = code.textContent;
    div.title = "Click to zoom";
    div.onclick = () => div.classList.toggle("zoom");
    code.parentElement.replaceWith(div);
    return div;
  });
  // On failure the source text stays visible, so nothing is lost.
  loadMermaid().then((m) => m.run({ nodes })).catch(() => {});
}

function render(md, target, { editable = false } = {}) {
  target.innerHTML = DOMPurify.sanitize(marked.parse(md || ""));
  renderDiagrams(target);

  target.querySelectorAll("blockquote").forEach((bq) => {
    const first = bq.querySelector("p");
    const m = first && first.innerHTML.match(/^\s*\[!(\w+)\]\s*(<br>)?\s*/i);
    if (!m || !CALLOUTS[m[1].toUpperCase()]) return;
    const kind = m[1].toUpperCase();
    first.innerHTML = first.innerHTML.slice(m[0].length);
    if (!first.textContent.trim()) first.remove();
    bq.classList.add("callout", `callout-${kind.toLowerCase()}`);
    const title = document.createElement("div");
    title.className = "callout-title";
    title.textContent = CALLOUTS[kind];
    bq.prepend(title);
  });

  const used = new Set();
  let sectionIndex = 0;
  target.querySelectorAll("h2, h3").forEach((h) => {
    let id = slug(h.textContent);
    while (used.has(id)) id += "-2";
    used.add(id);
    h.id = id;
    const link = document.createElement("a");
    link.className = "anchor";
    link.href = `#${id}`;
    link.title = "Copy link to this section";
    link.textContent = "#";
    link.onclick = (e) => {
      e.preventDefault();
      history.replaceState(null, "", `#${id}`);
      navigator.clipboard?.writeText(location.href);
      setStatus("Link copied");
    };
    h.appendChild(link);
    if (editable && h.tagName === "H2") {
      const btn = document.createElement("button");
      btn.className = "section-edit";
      btn.title = "Edit this section";
      btn.textContent = "✎";
      const idx = sectionIndex;
      btn.onclick = () => requestEdit(idx);
      h.appendChild(btn);
    }
    if (h.tagName === "H2") sectionIndex++;
  });
}

function buildToc() {
  const heads = [...$("view").querySelectorAll("h2, h3")];
  const label = (h) => h.firstChild.textContent;

  // Right: every heading on the page.
  $("toc").innerHTML = "";
  heads.forEach((h) => {
    const a = document.createElement("a");
    a.href = `#${h.id}`;
    a.textContent = label(h);
    a.className = h.tagName.toLowerCase();
    a.dataset.target = h.id;
    $("toc").appendChild(a);
  });

  // Left: MkDocs-style nav, one entry per section, sub-headings nested under it.
  $("nav").innerHTML = "";
  let group = null;
  heads.forEach((h) => {
    const a = document.createElement("a");
    a.href = `#${h.id}`;
    a.textContent = label(h);
    a.dataset.target = h.id;
    if (h.tagName === "H2") {
      const li = document.createElement("li");
      li.appendChild(a);
      group = document.createElement("ul");
      li.appendChild(group);
      $("nav").appendChild(li);
    } else if (group) {
      const li = document.createElement("li");
      li.appendChild(a);
      group.appendChild(li);
    }
  });
  spy();
}

// Highlight the section being read, in both the left nav and the right TOC.
function spy() {
  const heads = [...$("view").querySelectorAll("h2, h3")];
  let current = heads[0];
  for (const h of heads) if (h.getBoundingClientRect().top < 140) current = h;
  if (!current) return;
  let section = current;
  while (section && section.tagName !== "H2") section = heads[heads.indexOf(section) - 1];
  document.querySelectorAll("[data-target]").forEach((a) => {
    a.classList.toggle("active", a.dataset.target === current.id);
    a.parentElement.classList.toggle("open", a.closest("#nav") && a.dataset.target === section?.id);
  });
}
window.addEventListener("scroll", () => requestAnimationFrame(spy), { passive: true });

function setStatus(text, error = false) {
  $("status").textContent = text;
  $("status").classList.toggle("error", error);
}

function toBase64(text) {
  const bytes = new TextEncoder().encode(text);
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}
const fromBase64 = (b64) => new TextDecoder().decode(Uint8Array.from(atob(b64.replace(/\s/g, "")), (c) => c.charCodeAt(0)));

function ghHeaders(token = creds().token) {
  const h = { accept: "application/vnd.github+json", "x-github-api-version": "2022-11-28" };
  if (token) h.authorization = `Bearer ${token}`;
  return h;
}

const fileUrl = () => `${GH}/repos/${CFG.repo}/contents/${encodeURI(CFG.path)}`;

/** Read the doc. Uses the ETag so unchanged polls cost nothing against GitHub's rate limit. */
/** The sha GitHub's API reports for a file (git's blob hash), so raw reads can still detect stale saves. */
async function blobSha(text) {
  const bytes = new TextEncoder().encode(text);
  const head = new TextEncoder().encode(`blob ${bytes.length}\0`);
  const all = new Uint8Array(head.length + bytes.length);
  all.set(head);
  all.set(bytes, head.length);
  const hash = await crypto.subtle.digest("SHA-1", all);
  return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * Read the doc. Signed out, read from raw.githubusercontent.com: GitHub's API allows only 60
 * anonymous reads an hour per network, shared with every tab and agent session there. Raw has no
 * such limit but is cached for a few minutes. Signed in, use the API (5,000 an hour, fresher).
 */
async function readDoc() {
  if (!creds().token) {
    const res = await fetch(`https://raw.githubusercontent.com/${CFG.repo}/${CFG.branch}/${encodeURI(CFG.path)}`, { cache: "no-store" });
    if (!res.ok) throw new Error(`Couldn't load the doc (GitHub ${res.status})`);
    const content = await res.text();
    return { content, sha: await blobSha(content) };
  }
  const headers = ghHeaders();
  if (state.etag) headers["if-none-match"] = state.etag;
  const res = await fetch(`${fileUrl()}?ref=${encodeURIComponent(CFG.branch)}`, { headers, cache: "no-store" });
  if (res.status === 304) return null;
  if (res.status === 401) { localStorage.removeItem("ff-gh-token"); throw new Error("Your GitHub token expired. Click Edit to add a new one."); }
  if (res.status === 403 || res.status === 429) throw new Error("GitHub rate limit hit. Wait a few minutes.");
  if (!res.ok) throw new Error(`Couldn't load the doc (GitHub ${res.status})`);
  state.etag = res.headers.get("etag");
  const data = await res.json();
  return { content: fromBase64(data.content), sha: data.sha };
}

async function writeDoc(content, sha, message) {
  const res = await fetch(fileUrl(), {
    method: "PUT",
    headers: { ...ghHeaders(), "content-type": "application/json" },
    body: JSON.stringify({ message, content: toBase64(content), sha, branch: CFG.branch }),
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 409 || (res.status === 422 && /sha/i.test(data.message || ""))) throw Object.assign(new Error("conflict"), { status: 409 });
  if (res.status === 401 || res.status === 403 || res.status === 404) throw Object.assign(new Error("no access"), { status: 401 });
  if (!res.ok) throw new Error(data.message || `GitHub ${res.status}`);
  return { sha: data.content.sha };
}

function showDoc(content, sha) {
  state.content = content;
  state.sha = sha;
  render(content, $("view"), { editable: true });
  buildToc();
  if (location.hash) document.getElementById(decodeURIComponent(location.hash.slice(1)))?.scrollIntoView();
}

async function load({ quiet = false } = {}) {
  try {
    const data = await readDoc();
    if (data && data.sha !== state.sha) showDoc(data.content, data.sha);
    setStatus(`Up to date · ${new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })}`);
  } catch (err) {
    if (!quiet) setStatus(err.message, true);
  }
}

// ---- Editing: the whole doc, or one "## " section spliced back in ----

function requestEdit(sectionIdx) {
  if (!creds().token) {
    state.pendingEdit = sectionIdx;
    return $("login").showModal();
  }
  startEdit(sectionIdx);
}

function startEdit(sectionIdx) {
  const lines = state.content.split("\n");
  let range = { start: 0, end: lines.length, label: "Editing the whole doc" };
  if (sectionIdx !== null && sectionIdx !== undefined) {
    const s = sections(state.content)[sectionIdx];
    if (s) range = { start: s.start, end: s.end, label: `Editing: ${s.title}` };
  }
  const original = lines.slice(range.start, range.end).join("\n");
  state.editing = { ...range, original };
  $("view").hidden = true;
  $("editor").hidden = false;
  $("edit").hidden = true;
  $("save").hidden = false;
  $("cancel").hidden = false;
  document.querySelector("main").classList.add("editing");
  setStatus(range.label);
  $("source").value = original;
  render(original, $("preview"));
  $("source").focus();
}

function stopEdit() {
  state.editing = null;
  $("view").hidden = false;
  $("editor").hidden = true;
  $("edit").hidden = false;
  $("save").hidden = true;
  $("cancel").hidden = true;
  document.querySelector("main").classList.remove("editing");
}

async function save() {
  const { start, end, original } = state.editing;
  const edited = $("source").value;
  if (edited === original) return stopEdit();
  const lines = state.content.split("\n");
  const content = [...lines.slice(0, start), ...edited.replace(/\n+$/, "").split("\n"), ...(end < lines.length ? [""] : []), ...lines.slice(end)]
    .join("\n")
    .replace(/\n{3,}/g, "\n\n");
  $("save").disabled = true;
  setStatus("Saving…");
  try {
    const section = state.editing.label.replace(/^Editing:? ?/, "") || "the doc";
    const out = await writeDoc(content, state.sha, `Edit ${section} from the context site`);
    state.etag = null;
    stopEdit();
    showDoc(content, out.sha);
    setStatus("Saved");
  } catch (err) {
    if (err.status === 401) {
      localStorage.removeItem("ff-gh-token");
      setStatus("GitHub refused the save. Check your token has Contents: write on the repo, then click Edit again.", true);
    }
    else if (err.status === 409) setStatus("A teammate or an agent saved first. Copy your edits, then Cancel to reload.", true);
    else setStatus(err.message, true);
  } finally {
    $("save").disabled = false;
  }
}

$("edit").onclick = () => requestEdit(null);
$("cancel").onclick = () => { stopEdit(); state.sha = null; state.etag = null; load(); };
$("save").onclick = save;
$("source").addEventListener("input", () => render($("source").value, $("preview")));
$("loginForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const token = $("token").value.trim();
  $("login-error").textContent = "";
  const res = await fetch(`${GH}/user`, { headers: ghHeaders(token) }).catch(() => null);
  if (!res || !res.ok) { $("login-error").textContent = "GitHub didn't accept that token."; return; }
  const user = await res.json();
  localStorage.setItem("ff-gh-token", token);
  localStorage.setItem("ff-gh-login", user.login);
  $("login").close();
  setStatus(`Signed in as ${user.login}`);
  // Raw reads can be a few minutes old: refresh through the API before editing.
  state.etag = null;
  await load({ quiet: true });
  if (state.pendingEdit !== undefined) { startEdit(state.pendingEdit); state.pendingEdit = undefined; }
});
window.addEventListener("beforeunload", (e) => {
  if (state.editing && $("source").value !== state.editing.original) e.preventDefault();
});

// ---- Search ----

// Turn a section into readable plain-text lines: one per paragraph, bullet or table row.
function readableLines(body) {
  const out = [];
  let para = [];
  let sub = null;
  const clean = (t) => t
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")   // links -> their text
    .replace(/[*_`]+/g, "")                    // bold, italics, code ticks
    .replace(/^\s*>\s?/, "")                   // quote markers
    .replace(/^\s*\[!\w+\]\s*/, "")            // callout tags
    .replace(/\s+/g, " ").trim();
  const flush = () => { if (para.length) out.push({ sub, text: clean(para.join(" ")) }); para = []; };
  for (const raw of body.split("\n")) {
    const line = raw.trim();
    if (/^## /.test(line)) continue;
    if (/^### /.test(line)) { flush(); sub = clean(line.slice(4)); continue; }
    if (!line || /^>\s*$/.test(line) || /^>\s*\[!\w+\]\s*$/.test(line)) { flush(); continue; }
    if (/^\|?\s*:?-{3,}/.test(line)) continue;                       // table divider
    if (line.startsWith("|")) {                                       // table row -> "A: B"
      flush();
      const cells = line.replace(/^\||\|$/g, "").split("|").map((c) => clean(c)).filter(Boolean);
      if (cells.length) out.push({ sub, text: cells.length > 1 ? `${cells[0]}: ${cells.slice(1).join(" · ")}` : cells[0] });
      continue;
    }
    if (/^([-*+]|\d+\.)\s/.test(line)) { flush(); para = [line.replace(/^([-*+]|\d+\.)\s/, "")]; continue; }
    if (/^```/.test(line)) continue;
    para.push(line.replace(/^>\s?/, ""));
  }
  flush();
  return out.filter((l) => l.text);
}

// Cut a long line to ~170 characters around the match, on word boundaries.
function excerpt(text, at, len) {
  if (text.length <= 170) return text;
  let start = Math.max(0, at - 60);
  let end = Math.min(text.length, at + len + 110);
  if (start > 0) start = text.indexOf(" ", start) + 1;
  if (end < text.length) end = text.lastIndexOf(" ", end);
  return (start > 0 ? "… " : "") + text.slice(start, end) + (end < text.length ? " …" : "");
}

function search(q) {
  const box = $("results");
  if (q.length < 2) return (box.hidden = true);
  const needle = q.toLowerCase();
  const all = [{ title: "Overview", body: state.content.split(/\n## /)[0].replace(/^# .*\n/, "") }, ...sections(state.content)];
  const groups = [];
  for (const s of all) {
    const lines = readableLines(s.body);
    const matches = [];
    for (const l of lines) {
      const at = l.text.toLowerCase().indexOf(needle);
      if (at !== -1) matches.push({ ...l, text: excerpt(l.text, at, q.length) });
      if (matches.length === 2) break;
    }
    const inTitle = s.title.toLowerCase().includes(needle);
    if (!matches.length && !inTitle) continue;
    if (!matches.length && lines[0]) matches.push({ ...lines[0], text: excerpt(lines[0].text, 0, 0) });
    groups.push({ id: s.title === "Overview" ? "" : slug(s.title), title: s.title, matches });
  }
  const mark = (t) => escapeHtml(t).replace(new RegExp(escapeHtml(q).replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "ig"), (m) => `<mark>${m}</mark>`);
  box.innerHTML = groups.length
    ? `<div class="results-count">${groups.length} section${groups.length > 1 ? "s" : ""} match</div>` +
      groups.map((g) => `<a href="#${g.id}"><strong>${mark(g.title)}</strong>${g.matches
        .map((m) => `<span>${m.sub ? `<em>${escapeHtml(m.sub)} › </em>` : ""}${mark(m.text)}</span>`).join("")}</a>`).join("")
    : `<div class="none">No results for “${escapeHtml(q)}”</div>`;
  box.hidden = false;
}

$("search").addEventListener("input", () => search($("search").value.trim()));
$("search").addEventListener("keydown", (e) => {
  if (e.key === "Enter") $("results").querySelector("a")?.click();
});
$("results").addEventListener("click", (e) => {
  const a = e.target.closest("a");
  if (!a) return;
  e.preventDefault();
  const id = a.getAttribute("href").slice(1);
  (id ? document.getElementById(id) : $("view")).scrollIntoView({ behavior: "smooth" });
  history.replaceState(null, "", id ? `#${id}` : location.pathname);
  $("results").hidden = true;
  $("search").value = "";
  $("search").blur();
});
document.addEventListener("click", (e) => { if (!e.target.closest(".search")) $("results").hidden = true; });
document.addEventListener("keydown", (e) => {
  const typing = /INPUT|TEXTAREA/.test(document.activeElement?.tagName);
  if (e.key === "/" && !typing) { e.preventDefault(); $("search").focus(); }
  if (e.key === "Escape") { $("results").hidden = true; $("search").blur(); }
  if (state.editing && (e.metaKey || e.ctrlKey) && e.key === "s") { e.preventDefault(); save(); }
});

$("history").href = `https://github.com/${CFG.repo}/commits/${CFG.branch}/${CFG.path}`;
$("github-edit").href = `https://github.com/${CFG.repo}/edit/${CFG.branch}/${CFG.path}`;
load();
// Pick up edits from teammates and their AI agents every 30 seconds while reading.
setInterval(() => { if (!state.editing) load({ quiet: true }); }, 30000);
