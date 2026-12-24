import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync, openSync } from "node:fs";
import http from "node:http";
import { homedir } from "node:os";
import { join, resolve } from "node:path";

const [appArg, commandArg, outArg, ...lanes] = process.argv.slice(2);
const app = resolve(appArg), command = resolve(commandArg), out = resolve(outArg);
const mac = process.platform === "darwin";
const STUCK = 30_000;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const rows = [];

function server() {
  const waiting = new Map(), reached = new Set(), seen = new Map(), state = { stalled: false };
  const s = http.createServer((q, r) => {
    const u = new URL(q.url, "http://127.0.0.1"), id = u.searchParams.get("id");
    if (u.pathname === "/shown") { seen.set(id, (seen.get(id) ?? 0) + 1); waiting.get(id)?.(); return r.writeHead(204).end(); }
    if (u.pathname === "/page") {
      reached.add(id);
      if (state.stalled) return;
      r.writeHead(200, { "content-type": "text/html", "cache-control": "no-store" });
      return r.end(`<!doctype html><title>page ${id}</title><script>fetch("/shown?id=${id}",{method:"POST"})</script>`);
    }
    r.writeHead(404).end();
  });
  let n = 0;
  return new Promise((done) => s.listen(0, "127.0.0.1", () => done({
    state, seen,
    fresh() { const id = String(++n); return { id, url: `http://127.0.0.1:${s.address().port}/page?id=${id}` }; },
    async time(open) {
      const { id, url } = this.fresh();
      const shown = new Promise((ok) => waiting.set(id, () => ok(true)));
      const from = performance.now();
      const made = await open(url);
      const ok = await Promise.race([shown, sleep(STUCK).then(() => false)]);
      return { ms: ok ? Math.round(performance.now() - from) : null, answered: reached.has(id), url, made };
    },
    close() { s.close(); s.closeAllConnections(); },
  })));
}

function seed(data) {
  const profile = { id: "default", name: "Personal", color: "blue", icon: null, createdAt: 1 };
  const window = { id: "w1", profileId: "default", incognito: false, sidebarOpen: true, frame: [80, 80, 1080, 720], createdAt: 1, tabIds: [], activeTabIds: {} };
  const settings = { defaultProfileId: "default", onboardingCompleted: true, cliControl: true, restoreSession: true, warnBeforeQuitting: false, warnBeforeClosingWindow: false, warnBeforeClosingLastTab: false };
  const empty = Object.fromEntries(["tabs", "groups", "splits", "closedTabs", "closedWindows", "closedGroups", "cleanedTabs"].map((k) => [k, []]));
  writeFileSync(join(data, "session.json"), JSON.stringify({ version: 2, profiles: { default: profile }, profileOrder: ["default"], windows: [window], windowOrder: ["w1"], focusedWindowId: "w1", ...empty, settings }));
  writeFileSync(join(data, "telemetry.json"), JSON.stringify({ sharing: false, installId: null, decidedAt: 1, askDoneAt: 1 }), { mode: 0o600 });
}

function caller(data, home) {
  return (method, params = {}, seconds = 20) => new Promise((done, fail) => {
    const c = spawn(command, ["call", method, "--params", JSON.stringify(params), "--json", "--timeout", String(seconds), "--data-dir", data], { env: { PATH: "/usr/bin:/bin:/usr/sbin:/sbin", HOME: home, TMPDIR: home, DO_NOT_TRACK: "1", ARDIA_TELEMETRY: "0" }, stdio: ["ignore", "pipe", "pipe"] });
    let o = "", e = "";
    c.stdout.on("data", (d) => (o += d)); c.stderr.on("data", (d) => (e += d)); c.on("error", fail);
    c.on("close", (code) => code ? fail(new Error(`${method}: ${(e || o).trim().slice(0, 400)}`)) : done(o.trim() ? JSON.parse(o) : null));
  });
}

async function start(base, log) {
  const data = join(base, "d"), home = join(base, "h");
  const env = { ARDIA_BACKGROUND: "1", ARDIA_DATA_DIR: data, ARDIA_DISABLE_UPDATE_PREWARM: "1", RUST_LOG: "info" };
  const fd = openSync(log, "a");
  const child = mac
    ? spawn("/usr/bin/open", ["-g", "-n", "-W", "--stdout", log, "--stderr", log, ...Object.entries(env).flatMap(([k, v]) => ["--env", `${k}=${v}`]), app], { stdio: "ignore", detached: true })
    : spawn(join(app, "bin/ardia"), ["--no-onboarding", "--ozone-platform=x11", "--password-store=basic", "--no-sandbox"], { detached: true, stdio: ["ignore", fd, fd], env: { PATH: process.env.PATH, LANG: "en_US.UTF-8", DISPLAY: process.env.DISPLAY, XDG_RUNTIME_DIR: home, XDG_SESSION_TYPE: "x11", HOME: home, XDG_CONFIG_HOME: join(home, "c"), XDG_CACHE_HOME: join(home, "k"), XDG_DATA_HOME: join(home, "s"), XDG_STATE_HOME: join(home, "t"), ...env } });
  let ended = false; child.on("close", () => (ended = true));
  const call = caller(data, home);
  const stop = async () => {
    for (const until = performance.now() + 20_000; performance.now() < until && !ended; await sleep(250)) await call("quit", {}, 5).catch(() => {});
    if (ended) return "clean";
    if (!mac) process.kill(-child.pid, "SIGKILL");
    return "had to be killed";
  };
  let why = "no answer";
  for (const until = performance.now() + 45_000; performance.now() < until && !ended; await sleep(250)) {
    if (!existsSync(join(data, "ArdiaControl.sock"))) { why = "no socket"; continue; }
    try { const s = await call("status", {}, 5); if (s.started) return { call, stop, version: s.version }; } catch (e) { why = e.message; }
  }
  await stop();
  throw new Error(`didn't start: ${why}; ${readFileSync(log, "utf8").slice(-1500)}`);
}

const pageRow = (name, p) => ({ name, ms: p.ms, answered: p.answered });
const savedTab = (data, url) => (JSON.parse(readFileSync(join(data, "session.json"), "utf8")).tabs ?? []).map((t) => (t.tab ?? t)).filter((t) => (t.pinnedUrl ?? "") === url || t.url === url).map((t) => ({ url: t.url, pinnedUrl: t.pinnedUrl, pinned: t.pinned }));

async function run(kind, number, web) {
  const base = mkdtempSync(join(homedir(), ".afr-")), data = join(base, "d");
  for (const d of [data, join(base, "h")]) mkdirSync(d, { mode: 0o700 });
  seed(data);
  const row = { kind, number, pages: [] }, log = join(out, `${kind}-${number}.log`);
  let copy;
  try {
    copy = await start(base, log);
    row.version = copy.version;
    const { call } = copy;
    let first;
    for (const until = performance.now() + 10_000; !first && performance.now() < until; await sleep(100)) first = (await call("windows"))[0]?.id;
    if (!first) throw new Error("no first window");
    const make = async (name) => (await call("profiles.create", { name })).id;
    if (kind.startsWith("one-profile")) {
      const second = await make("Second");
      await call("windows.switchProfile", { window: first, profile: second });
      if (kind.endsWith("back-and-forth")) { await call("windows.switchProfile", { window: first, profile: "default" }); await call("windows.switchProfile", { window: first, profile: second }); }
      row.pages.push(pageRow("new profile, same window", await web.time((url) => call("new_tab", { window: first, url }))));
      await call("windows.switchProfile", { window: first, profile: "default" });
      row.pages.push(pageRow("default profile, same window", await web.time((url) => call("new_tab", { window: first, url }))));
    } else if (kind.startsWith("pins-")) {
      const show = (profile) => copy.call("windows.switchProfile", { window: first, profile });
      const pins = async () => (await copy.call("tabs.list")).filter((t) => t.pinned).map((t) => ({ id: t.id, url: t.url, pinnedUrl: t.pinnedUrl, title: t.title, page: t.page }));
      const savedPins = () => JSON.parse(readFileSync(join(data, "session.json"), "utf8")).tabs.map((t) => t.tab ?? t).filter((t) => t.pinnedUrl).map((t) => ({ url: t.url, pinnedUrl: t.pinnedUrl }));
      const second = await make("Second");
      for (const profile of ["default", second]) {
        await show(profile);
        const page = await web.time((url) => call("new_tab", { window: first, url }));
        row.pages.push(pageRow("page to pin", page));
        const tab = (await call("tabs.list")).find((t) => t.url === page.url);
        await call("apply", { ops: [{ op: "tab.pin", tabs: [tab.id], as: number % 2 ? "tile" : "row" }] });
        await call("new_tab", { window: first });
      }
      await show("default");
      await sleep(1500);
      await copy.stop(); copy = null;
      row.pin = { saved: savedPins() };
      if (kind.startsWith("pins-fresh-")) {
        const session = readFileSync(join(data, "session.json"));
        rmSync(data, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
        mkdirSync(data, { mode: 0o700 });
        seed(data);
        writeFileSync(join(data, "session.json"), session);
      }
      copy = await start(base, log);
      for (let i = 0; i < 40 && !(await copy.call("windows"))[0]; i++) await sleep(250);
      first = (await copy.call("windows"))[0].id;
      if (kind.endsWith("in-the-hang")) {
        const more = [];
        for (let i = 0; i < 4; i++) more.push((await copy.call("profiles.create", { name: `P${i}` })).id);
        for (const [i, profile] of more.entries()) {
          const w = await copy.call("windows.create", { profile, ...(i % 2 ? { url: web.fresh().url } : {}) });
          await copy.call("windows.close", { window: w.id });
        }
        await sleep(1500);
        row.pages.push(pageRow("page after the quick profiles", await web.time((url) => copy.call("new_tab", { window: first, url }))));
      } else web.state.stalled = true;
      const before = await pins();
      for (const [i, profile] of ["default", second].entries()) {
        await show(profile);
        await copy.call("apply", { ops: [{ op: "tab.activate", tab: before[i].id }] });
        await sleep(12000);
      }
      row.pin.afterClicking = await pins();
      await copy.stop(); copy = null;
      web.state.stalled = false;
      row.pin.savedAfterQuit = savedPins();
      copy = await start(base, log);
      await sleep(3000);
      row.pin.reopened = await pins();
    } else if (kind === "pinned-tab") {
      const page = await web.time((url) => call("new_tab", { window: first, url }));
      row.pages.push(pageRow("page before pinning", page));
      const tab = (await call("tabs.list")).find((t) => t.url === page.url);
      await call("apply", { ops: [{ op: "tab.pin", tabs: [tab.id], as: "row" }] });
      await sleep(1000);
      const id = new URL(page.url).searchParams.get("id");
      const pins = async () => (await copy.call("tabs.list")).filter((t) => t.pinned).map((t) => ({ url: t.url, pinnedUrl: t.pinnedUrl, title: t.title, page: t.page, active: t.active }));
      const savedPins = () => JSON.parse(readFileSync(join(data, "session.json"), "utf8")).tabs.map((t) => t.tab ?? t).filter((t) => t.pinnedUrl).map((t) => ({ url: t.url, pinnedUrl: t.pinnedUrl }));
      row.pin = { wanted: page.url };
      await copy.stop(); copy = null; row.pin.savedWhileFine = savedPins();
      web.state.stalled = true;
      try {
        copy = await start(base, log); await sleep(5000);
        row.pin.whilePagesHang = await pins();
        await copy.stop(); copy = null; row.pin.savedWhilePagesHang = savedPins();
      } finally { web.state.stalled = false; }
      const shownBefore = web.seen.get(id) ?? 0;
      copy = await start(base, log);
      for (const until = performance.now() + 20_000; performance.now() < until && (web.seen.get(id) ?? 0) === shownBefore; ) await sleep(250);
      row.pin.reopened = await pins();
      row.pin.pageCameBack = (web.seen.get(id) ?? 0) > shownBefore;
    } else {
      const made = [];
      for (let i = 0; i < 4; i++) made.push(await make(`P${i}`));
      for (const [i, profile] of made.entries()) {
        const w = await call("windows.create", { profile, ...(i % 2 ? { url: web.fresh().url } : {}) });
        await call("windows.close", { window: w.id });
      }
      await sleep(1500);
      const before = new Set((await call("tabs.list")).map((t) => t.id));
      const opened = await Promise.all([["default", "default profile"], [made[0], "first new profile"], [made[1], "second new profile"]].map(([profile, name]) => web.time((url) => call("windows.create", { profile, url })).then((p) => ({ ...p, name }))));
      for (const p of opened) row.pages.push(pageRow(p.name, p));
      const tabs = (await call("tabs.list")).filter((t) => !before.has(t.id));
      const target = opened[0], tab = tabs.find((t) => t.url === target.url || t.windowId === target.made?.id || t.window === target.made?.id);
      row.pin = { found: Boolean(tab), hung: target.ms === null };
      if (tab) {
        await call("apply", { ops: [{ op: "tab.pin", tabs: [tab.id], as: "row" }] });
        const live = (await call("tabs.list")).find((t) => t.id === tab.id);
        row.pin.live = { url: live?.url, pinnedUrl: live?.pinnedUrl, pinned: live?.pinned };
        row.quit = await copy.stop(); copy = null;
        row.pin.saved = savedTab(data, target.url);
        copy = await start(base, log);
        await sleep(2000);
        const again = (await copy.call("tabs.list")).filter((t) => t.pinned || t.pinnedUrl);
        row.pin.reopened = again.map((t) => ({ url: t.url, pinnedUrl: t.pinnedUrl, pinned: t.pinned, title: t.title }));
        row.pin.wanted = target.url;
        row.pages.push(pageRow("default profile after reopening", await web.time((url) => copy.call("windows.create", { profile: "default", url }))));
      }
    }
  } catch (e) { row.error = e.message; web.state.stalled = false; }
  if (copy) row.quit = await copy.stop();
  const text = existsSync(log) ? readFileSync(log, "utf8") : "";
  if (text.includes("runs on the mock engine")) { row.error = "mock engine"; row.pages = []; }
  row.limitLetGo = text.includes("content scripts still not ready");
  rmSync(base, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  console.log(JSON.stringify(row));
  rows.push(row);
  writeFileSync(join(out, "rows.json"), JSON.stringify(rows, null, 1));
}

mkdirSync(out, { recursive: true });
const web = await server();
for (const lane of lanes) {
  const [kind, count] = lane.split(":");
  for (let i = 1; i <= Number(count); i++) await run(kind === "one-profile" && i % 2 === 0 ? "one-profile-back-and-forth" : kind, i, web);
}
web.close();
process.exit(rows.some((r) => r.error) ? 1 : 0);
