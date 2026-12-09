// Removes what an interrupted live sandbox run left behind, using the journal that run wrote (BLYG_LIVE_JOURNAL).
//   BLYG_SANDBOX_TOKEN=... node scripts/live-sandbox-sweep.mjs <journal>          lists what it would remove
//   BLYG_SANDBOX_TOKEN=... node scripts/live-sandbox-sweep.mjs <journal> --apply  removes it
// Only items named by the journal's "item" lines are touched: each was made by that run and its create reply was read.
// A "create-attempt" with no matching "item" line is a create whose reply was lost; the sweeper reports it as unresolved
// and never guesses at an owner. A journal must start with one "mode draft|publish run <id>" line and hold no second one.
// Exit status is non-zero unless every item is confirmed removed: a draft discarded then 404, a public item withdrawn then "withdrawn".
import fs from "node:fs";
const base = "https://blyg-sandbox.exe.xyz/api";
const H = { authorization: `Bearer ${process.env.BLYG_SANDBOX_TOKEN}`, "content-type": "application/json" };
const apply = process.argv.includes("--apply");
const fail = (m) => { console.error(m); process.exit(2); };
if (!process.env.BLYG_SANDBOX_TOKEN || !process.argv[2]) fail("needs BLYG_SANDBOX_TOKEN and a journal path");
const lines = fs.readFileSync(process.argv[2], "utf8").split("\n").filter(Boolean);
const heads = lines.filter((l) => l.startsWith("mode "));
const m = /^mode (draft|publish) run [0-9A-F-]{36}$/.exec(heads[0] ?? "");
if (heads.length !== 1 || lines[0] !== heads[0] || !m) fail("journal is not one run's: expected exactly one leading mode line");
const mode = m[1];
const known = /^(item [A-Za-z0-9_-]+|create-attempt)$/;
if (lines.slice(1).some((l) => !known.test(l))) fail("journal has lines this sweeper does not know");
const items = [...new Set(lines.filter((l) => l.startsWith("item ")).map((l) => l.slice(5)))];
const attempts = lines.filter((l) => l === "create-attempt").length;
let unconfirmed = 0;
if (attempts > items.length) { console.log(`unresolved: ${attempts - items.length} create(s) with no readable reply; not adopted, left alone`); unconfirmed++; }
const get = (id) => fetch(`${base}/items/${id}`, { headers: H, redirect: "manual" });
for (const id of items) {
  const g = await get(id);
  if (g.status === 404) { console.log(id, "already gone"); continue; }
  const it = g.status === 200 ? await g.json() : {};
  if (it.id !== id || !Number.isInteger(it.revision) || typeof it.status !== "string") { console.log(id, "unreadable, status", g.status); unconfirmed++; continue; }
  console.log(id, it.status, apply ? "" : "(would remove)");
  if (it.status === "withdrawn" && mode === "publish") continue;
  const expected = it.status === "draft" ? "draft" : it.status === "public" && mode === "publish" ? "public" : null;
  if (!expected) { console.log(" left alone: status", it.status, "in a", mode, "run"); unconfirmed++; continue; }
  if (!apply) { unconfirmed++; continue; }
  const body = JSON.stringify({ expectedRevision: it.revision });
  const r = expected === "public" ? await fetch(`${base}/items/${id}/withdraw`, { method: "POST", headers: H, body, redirect: "manual" })
    : await fetch(`${base}/items/${id}`, { method: "DELETE", headers: H, body, redirect: "manual" });
  const out = r.status === 200 ? await r.json() : {};
  const after = await get(id);
  const back = after.status === 200 ? await after.json() : {};
  const ok = expected === "draft" ? out.outcome === "discarded" && after.status === 404
    : out.ok === true && after.status === 200 && back.id === id && back.status === "withdrawn";
  console.log(" ->", r.status, "then", after.status, ok ? "confirmed" : "NOT CONFIRMED");
  if (!ok) unconfirmed++;
}
if (unconfirmed) { console.error(`${unconfirmed} item(s) not confirmed removed`); process.exit(1); }
