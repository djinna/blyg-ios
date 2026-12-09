// Removes what an interrupted live sandbox run left behind, using the journal the run wrote (BLYG_LIVE_JOURNAL).
//   BLYG_SANDBOX_TOKEN=... node scripts/live-sandbox-sweep.mjs <journal>          lists what it would remove
//   BLYG_SANDBOX_TOKEN=... node scripts/live-sandbox-sweep.mjs <journal> --apply  removes it
// Items are the journal's "item" lines plus, when it has a "before" line, any item on the blyg that was not there before
// (a create whose reply was lost). A draft is discarded, a public item withdrawn; each is read back afterwards.
import fs from "node:fs";
const base = "https://blyg-sandbox.exe.xyz/api";
const H = { authorization: `Bearer ${process.env.BLYG_SANDBOX_TOKEN}`, "content-type": "application/json" };
const apply = process.argv.includes("--apply");
const lines = fs.readFileSync(process.argv[2], "utf8").split("\n");
const mine = new Set(lines.filter((l) => l.startsWith("item ")).map((l) => l.slice(5)));
const beforeLine = lines.find((l) => l.startsWith("before "));
if (beforeLine) {
  const before = new Set(beforeLine.slice(7).split(" ").filter(Boolean));
  let cursor = "";
  for (let page = 0; page < 10; page++) {
    const r = await fetch(`${base}/items?limit=100${cursor}`, { headers: H, redirect: "manual" });
    const j = await r.json();
    for (const it of j.items) if (!before.has(it.id)) mine.add(it.id);
    if (!j.page.nextCursor) break;
    cursor = `&cursor=${encodeURIComponent(j.page.nextCursor)}`;
  }
}
for (const id of mine) {
  const g = await fetch(`${base}/items/${id}`, { headers: H, redirect: "manual" });
  if (g.status === 404) { console.log(id, "already gone"); continue; }
  const it = await g.json();
  console.log(id, it.status, apply ? "" : "(would remove)");
  if (!apply || it.status === "withdrawn") continue;
  const body = JSON.stringify({ expectedRevision: it.revision });
  const r = it.status === "public" ? await fetch(`${base}/items/${id}/withdraw`, { method: "POST", headers: H, body, redirect: "manual" })
    : await fetch(`${base}/items/${id}`, { method: "DELETE", headers: H, body, redirect: "manual" });
  const after = await fetch(`${base}/items/${id}`, { headers: H, redirect: "manual" });
  console.log(" ->", r.status, "then", after.status, after.status === 200 ? (await after.json()).status : "");
}
