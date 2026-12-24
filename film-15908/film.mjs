import { createServer } from "node:http";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { GpuiControl, gpuiSeedSession, writeGpuiAccess } from "../scripts/benchmarks/desktop/gpui-driver.mjs";
import { buildLaunchEnv, defaultDeps, pickTapVideo } from "../scripts/agent/film-flow-lib.mjs";

const [, , name, app, out] = process.argv;
const BACK = { x: 244, y: 30 };
const ROW = { x: 546, y: 215 };
const AWAY = { x: 700, y: 400 };
const sleep = (ms) => new Promise((done) => setTimeout(done, Math.max(0, ms)));
const titles = { "/one": "Page 1", "/two": "Page 2", "/three": "Page 3" };
const server = createServer((request, response) => {
  const title = titles[request.url];
  if (!title) return response.writeHead(404).end();
  response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
  response.end(`<!doctype html><title>${title}</title><body style="font:600 56px system-ui;margin:60px">${title}</body>`);
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const port = server.address().port;
const here = `http://127.0.0.1:${port}`;
const deps = defaultDeps();
const root = realpathSync(mkdtempSync(join(homedir(), ".f9-")));
const data = join(root, "d");
const tap = join(root, "t");
mkdirSync(data, { mode: 0o700 });
mkdirSync(tap, { mode: 0o700 });
writeFileSync(join(data, "session.json"), JSON.stringify(gpuiSeedSession(`${here}/one`, { pageEngine: "webkit", appearance: "light", tabLayout: "sidebar", addressBar: "toolbar", restoreSession: true, warnBeforeQuitting: false })));
writeFileSync(join(data, "onboarding.json"), JSON.stringify({ version: 1, completedAt: 1 }));
writeFileSync(join(data, "telemetry.json"), JSON.stringify({ sharing: false, installId: null, decidedAt: 1, askDoneAt: 1 }));
writeGpuiAccess(data);
const copy = deps.prepareAppCopy(app, join(root, "app"));
writeFileSync(join(data, "release-notes.json"), JSON.stringify({ version: 1, lastVersion: deps.appVersion(copy), versionSource: "app" }));
const marks = {};
const mark = (label) => { marks[label] = Date.now(); };
let ctl = null;
let failed = null;
try {
  await deps.launchApp({ appCopy: copy, env: buildLaunchEnv({ dataDir: data, frameTapDir: tap, extraEnv: { ARDIA_TEST: "appMenu" } }), logPath: join(out, `${name}-app.log`) });
  ctl = await GpuiControl.open(data, { timeoutMs: 90_000 });
  const rows = async () => { const listed = await ctl.must("tabs.list", {}); return Array.isArray(listed) ? listed : listed.tabs; };
  const page = async () => (await rows()).find((row) => row.url.startsWith("http"));
  const until = async (ms, done) => {
    for (const end = Date.now() + ms; Date.now() < end; await sleep(40)) if (await done()) return true;
    return false;
  };
  const say = async (label) => console.log(name, label, JSON.stringify((await rows()).map((row) => ({ title: row.title, url: row.url.replace(`:${port}`, ""), active: row.active, loading: row.loading }))));
  const input = (...actions) => ctl.must("input", { actions });
  const click = (at) => input({ type: "move", ...at }, { type: "click", ...at });
  const key = async (stroke) => { await input({ type: "key", key: stroke }); await sleep(500); };
  const shows = (path) => until(15_000, async () => { const now = await page(); return !now.loading && now.title === titles[path] && now.url.endsWith(path); });
  const need = async (ok, what) => { if (!(await ok)) { await say("LAST"); throw new Error(what); } };
  await need(shows("/one"), "page 1 never loaded");
  const { id: tab } = await page();
  for (const path of ["/two", "/three"]) {
    await sleep(700);
    await ctl.must("tabs.navigate", { tab, url: `${here}${path}` });
    await need(shows(path), `${path} never loaded`);
  }
  await sleep(1200);
  await say("READY");
  mark("start");
  await sleep(1300);
  mark("history");
  const opened = await ctl.must("apply", { ops: [{ op: "open", urls: ["ardia://history"], activate: true }] });
  console.log(name, "OPENED", JSON.stringify(opened).slice(0, 300));
  await sleep(2000);
  mark("point");
  await input({ type: "move", ...ROW });
  await sleep(1300);
  const menu = join(data, "menu.json");
  writeFileSync(`${menu}.pick`, "remove");
  mark("remove");
  await input({ type: "click", ...ROW, button: "right" });
  await need(until(5000, async () => existsSync(menu) && !existsSync(`${menu}.pick`)), "the row's menu never opened");
  const items = JSON.parse(readFileSync(menu, "utf8"));
  console.log(name, "MENU", JSON.stringify(items.map((item) => item.title ?? "-")));
  if (!items.some((item) => item.id === "remove" && item.title === "Remove from History" && item.enabled)) throw new Error("no Remove from History in the menu");
  await input({ type: "move", ...AWAY });
  await sleep(2000);
  mark("return");
  await ctl.must("apply", { ops: [{ op: "tab.activate", tab }] });
  await sleep(1300);
  mark("back");
  await click(BACK);
  await until(4000, async () => { const now = await page(); return !now.loading && !now.url.endsWith("/three"); });
  await input({ type: "move", ...AWAY });
  await sleep(2200);
  mark("end");
  await say("LANDED");
  await sleep(500);
  await ctl.call("quit", {});
} catch (error) {
  failed = error;
} finally {
  ctl?.close();
  for (const end = Date.now() + 20_000; Date.now() < end && deps.listPids(copy).length; ) await sleep(200);
  for (const pid of deps.listPids(copy)) deps.killPid(pid, "SIGKILL");
  server.closeAllConnections();
  server.close();
  try {
    const video = pickTapVideo(tap);
    cpSync(video, join(out, `${name}.mp4`));
    const frames = readFileSync(video.replace(/\.mp4$/, ".frames.txt"), "utf8");
    writeFileSync(join(out, `${name}.frames.txt`), frames);
    marks.capture = Number(/capture_unix_ms (\d+)/.exec(frames)?.[1]);
  } catch (error) {
    failed ??= error;
  }
  writeFileSync(join(out, `${name}.json`), JSON.stringify(marks, null, 1));
  deps.forgetLaunchServices([copy]);
  rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
}
console.log(name, "MARKS", JSON.stringify(marks));
if (failed) console.log(name, "PROBLEM", String(failed?.stack ?? failed));
process.exit(0);
