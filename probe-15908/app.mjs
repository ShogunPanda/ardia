import { createServer } from "node:http";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { GpuiControl, gpuiSeedSession, writeGpuiAccess } from "../scripts/benchmarks/desktop/gpui-driver.mjs";
import { buildLaunchEnv, defaultDeps } from "../scripts/agent/film-flow-lib.mjs";

const [, , app, pageEngine] = process.argv;
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const server = createServer((request, response) => {
  response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
  response.end(`<!doctype html><title>${request.url}</title><h1>${request.url}</h1>`);
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const base = `http://127.0.0.1:${server.address().port}`;
const deps = defaultDeps();
const root = realpathSync(mkdtempSync(join(homedir(), ".pb-")));
const data = join(root, "d");
mkdirSync(data, { mode: 0o700 });
writeFileSync(join(data, "session.json"), JSON.stringify(gpuiSeedSession(`${base}/seed`, { pageEngine, appearance: "light", tabLayout: "sidebar", addressBar: "toolbar", restoreSession: true, warnBeforeQuitting: false })));
writeFileSync(join(data, "onboarding.json"), JSON.stringify({ version: 1, completedAt: 1 }));
writeFileSync(join(data, "telemetry.json"), JSON.stringify({ sharing: false, installId: null, decidedAt: 1, askDoneAt: 1 }));
writeGpuiAccess(data);
const copy = deps.prepareAppCopy(app, join(root, "app"));
writeFileSync(join(data, "release-notes.json"), JSON.stringify({ version: 1, lastVersion: deps.appVersion(copy), versionSource: "app" }));
let ctl;
let problems = 0;
try {
  await deps.launchApp({ appCopy: copy, env: buildLaunchEnv({ dataDir: data }), logPath: join(root, "app.log") });
  ctl = await GpuiControl.open(data, { timeoutMs: 60_000 });
  const rows = async () => { const l = await ctl.must("tabs.list", {}); return Array.isArray(l) ? l : l.tabs; };
  const at = async (path, ms = 10_000) => {
    for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) {
      const row = (await rows()).find((r) => r.url === `${base}${path}` && !r.loading && r.title === path);
      if (row) return row;
    }
    return null;
  };
  const path = (row) => row?.url?.replace(base, "") ?? "gone";
  const run = async (name, remove, middle) => {
    const p = (n) => `/${name}-${n}`;
    await ctl.must("apply", { ops: [{ op: "open", urls: [`${base}${p(1)}`], activate: true }] });
    const first = await at(p(1));
    if (!first) return console.log(pageEngine, name, "SETUP page 1 never loaded", JSON.stringify(await rows()));
    for (const n of [2, 3]) {
      await ctl.must("tabs.navigate", { tab: first.id, url: `${base}${p(n)}` });
      if (!(await at(p(n)))) return console.log(pageEngine, name, "SETUP page never loaded", n);
      await sleep(400);
    }
    await sleep(3000);
    const listed = async () => (await ctl.must("history.search", { query: `${name}-2` })).items.length;
    const had = await listed();
    const forget = async () => { if (remove) await ctl.must("history.remove", { urls: [`${base}${p(2)}`] }); await sleep(500); };
    const tab = await middle(first.id, forget, p(3));
    const left = await listed();
    await ctl.must("apply", { ops: [{ op: "tab.activate", tab }] });
    await sleep(500);
    const back = await ctl.call("input", { actions: [{ type: "move", x: 244, y: 30 }, { type: "click", x: 244, y: 30 }] });
    await sleep(2000);
    const now = (await rows()).find((r) => r.id === tab);
    console.log(pageEngine, "RESULT", name, JSON.stringify({ inChromiumHistoryBefore: had, inChromiumHistoryAfter: left, click: back.error?.message ?? "ok", backLandsOn: path(now), sameTabId: tab === first.id, engine: now?.engine }));
  };
  const closed = async (id, forget, last) => {
    await ctl.must("apply", { ops: [{ op: "tab.close", tabs: [id] }] });
    await sleep(700);
    await forget();
    const list = await ctl.must("closed.list", {});
    const items = Array.isArray(list) ? list : (list.items ?? list.closed ?? list.entries);
    if (!items?.length) throw new Error(`closed.list ${JSON.stringify(list).slice(0, 300)}`);
    await ctl.must("closed.restore", { id: items[0].id });
    const row = await at(last);
    if (!row) throw new Error(`not restored ${JSON.stringify(items[0]).slice(0, 300)}`);
    await sleep(500);
    return row.id;
  };
  const asleep = async (id, forget, last) => {
    const seed = (await rows()).find((r) => r.url === `${base}/seed`);
    await ctl.must("apply", { ops: [{ op: "tab.activate", tab: seed.id }] });
    await ctl.must("apply", { ops: [{ op: "tab.sleep", tabs: [id] }] });
    await sleep(700);
    await forget();
    await ctl.must("apply", { ops: [{ op: "tab.activate", tab: id }] });
    await at(last);
    await sleep(700);
    return id;
  };
  const open = async (id, forget) => { await forget(); return id; };
  for (const [name, remove, middle] of [["closed", true, closed], ["closedkept", false, closed], ["asleep", true, asleep], ["asleepkept", false, asleep], ["open", true, open], ["openkept", false, open]]) {
    try { await run(name, remove, middle); } catch (error) { problems += 1; console.log(pageEngine, "PROBLEM", name, String(error?.message ?? error)); }
  }
  await ctl.call("quit", {});
} catch (error) {
  problems += 1;
  console.log(pageEngine, "PROBLEM", String(error?.stack ?? error));
} finally {
  ctl?.close();
  for (const end = Date.now() + 8000; Date.now() < end && deps.listPids(copy).length; ) await sleep(200);
  for (const pid of deps.listPids(copy)) deps.killPid(pid, "SIGKILL");
  server.closeAllConnections();
  server.close();
  deps.forgetLaunchServices([copy]);
  rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
}
process.exit(problems ? 1 : 0);
