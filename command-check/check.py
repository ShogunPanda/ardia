import functools, hashlib, http.server, json, os, pathlib, platform, shutil, socketserver, subprocess, sys, threading, time, urllib.request

if os.environ.get("GITHUB_ACTIONS") != "true":
    sys.exit("this only runs on a throwaway CI machine")
VERSION, HERE = sys.argv[1], pathlib.Path(__file__).resolve().parent
WORK = pathlib.Path(os.environ["RUNNER_TEMP"]) / "command-check"
OUT = WORK / "out"
OUT.mkdir(parents=True)
MAC = sys.platform == "darwin"
ARCH = {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x64"}[platform.machine()]
SYSTEM = f"{'macos' if MAC else 'linux'}-{ARCH}"
APPS = {
    "0.2.52": ("v0.2.52", "Ardia-0.2.52.zip", "674719bbb13bb27657a9d3b8028e44bbfc5e063359e13dd4a4ad62a6aec847f0"),
    "nightly.10": ("v0.2.53-nightly.10", "Ardia-0.2.53-nightly.10.zip", "f4397399e04f3f7a2a80dbd6bd9cc752bd851b9d706dfaf0bb9e47681ab66ee3"),
}
LINUX_APP = "0.2.53-nightly.10"
OLD = {"macos-arm64": "3a055ca1bcb70a1a7972e1d5d96e7a68b8209fb1a4ceef51d8fb7aef0286d3cf", "linux-x64": "2b1d92816ee2f6fe50765cc98eaa9713c27f70975ca14d627efc3d62905a54bb", "linux-arm64": "bd41d4f3f56a2050e3d48415212fd269410498e916a44b6df96e97b00d98c3e7"}
rows, lock = [], threading.Lock()


def say(what, ok, detail=""):
    with lock:
        rows.append({"what": what, "ok": bool(ok), "detail": str(detail)[:600]})
        print("PASS" if ok else "FAIL", what, "" if ok else str(detail)[:600], flush=True)


def get(url, to):
    request = urllib.request.Request(url, headers={"User-Agent": "command-check"})
    with urllib.request.urlopen(request, timeout=300) as source, open(to, "wb") as target:
        shutil.copyfileobj(source, target)
    return hashlib.sha256(pathlib.Path(to).read_bytes()).hexdigest()


def run(args, home=None, wait=90, **more):
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": str(home or WORK), "DO_NOT_TRACK": "1", "ARDIA_TELEMETRY": "0", "LANG": "C.UTF-8", "TMPDIR": os.environ.get("TMPDIR", "/tmp"), **more}
    try:
        r = subprocess.run([str(a) for a in args], env=env, capture_output=True, text=True, timeout=wait)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        return "timeout", "", ""


def home(name):
    path = WORK / "homes" / name
    path.mkdir(parents=True)
    return path


release = json.load(urllib.request.urlopen(urllib.request.Request(f"https://api.github.com/repos/ardia-browser/plugins/releases/tags/cli-v{VERSION}", headers={"Authorization": f"Bearer {os.environ['GH_TOKEN']}", "User-Agent": "command-check"})))
assets = {a["name"]: a for a in release["assets"]}
wanted = [f"{kind}-{VERSION}-{where}.tar.gz{end}" for kind in ("ardia-cli", "cli-plugin") for where in ("macos-arm64", "linux-x64", "linux-arm64") for end in ("", ".sha256")] + ["install.sh", "install.sh.sha256"]
say("the release has all 14 files and nothing for Windows", sorted(assets) == sorted(wanted), sorted(set(assets) ^ set(wanted)))
files = {}
for name in (f"ardia-cli-{VERSION}-{SYSTEM}.tar.gz", f"cli-plugin-{VERSION}-{SYSTEM}.tar.gz", "install.sh"):
    files[name] = WORK / name
    digest = get(assets[name]["browser_download_url"], files[name])
    get(assets[name + ".sha256"]["browser_download_url"], WORK / (name + ".sha256"))
    said = (WORK / (name + ".sha256")).read_text().split()[0]
    say(f"{name} has the published checksum", digest == said and assets[name].get("digest") == f"sha256:{digest}", (digest, said, assets[name].get("digest")))
TARBALL = files[f"ardia-cli-{VERSION}-{SYSTEM}.tar.gz"]
SHA = hashlib.sha256(TARBALL.read_bytes()).hexdigest()
for name, top in ((f"ardia-cli-{VERSION}-{SYSTEM}.tar.gz", f"ardia-cli-{VERSION}"), (f"cli-plugin-{VERSION}-{SYSTEM}.tar.gz", "cli")):
    to = WORK / "unpacked" / top
    to.mkdir(parents=True)
    subprocess.run(["tar", "-xzf", files[name], "-C", to], check=True)
    code, out, err = run([to / top / "bin/ardia", "--version"], home(f"version-{top}"))
    say(f"the {top} build says {VERSION}", out.strip() == f"ardia {VERSION}", (code, out, err))
CLI = WORK / "unpacked" / f"ardia-cli-{VERSION}" / f"ardia-cli-{VERSION}" / "bin/ardia"
if MAC:
    for top in (f"ardia-cli-{VERSION}", "cli"):
        folder = WORK / "unpacked" / top / top
        for part in ("bin/ardia", "bin/ardia-core", "bin/ardia-libc.so", "libexec/esbuild"):
            r = subprocess.run(["codesign", "--verify", "--strict", "--check-notarization", "-R=notarized", folder / part], capture_output=True, text=True)
            team = subprocess.run(["codesign", "-dvv", folder / part], capture_output=True, text=True).stderr
            say(f"{top}/{part} is signed by Ardia and notarized", r.returncode == 0 and "TeamIdentifier=U5L5T3NGVV" in team, (r.stderr, team[-300:]))


def installs():
    where = home("install")
    for version, sha in (("0.11.0", OLD[SYSTEM]), (VERSION, SHA)):
        code, out, err = run(["sh", files["install.sh"], "--version", version, "--sha256", sha], where, 300)
        link = where / ".local/bin/ardia"
        says = run([link, "--version"], where)[1].strip() if link.exists() else "no link"
        say(f"the installer {'updates 0.11.0 to' if version == VERSION else 'installs'} {version}", code == 0 and says == f"ardia {version}", (code, says, out[-300:], err[-300:]))
    code, out, err = run(["sh", files["install.sh"], "--version", VERSION, "--sha256", "0" * 64], home("wrong"), 300)
    say("the installer refuses a wrong checksum", code == 1, (code, out[-200:], err[-200:]))
    code, out, err = run(["sh", files["install.sh"], "--uninstall"], where, 120)
    say("the installer removes the command again", code == 0 and not (where / ".local/bin/ardia").exists(), (code, out, err))


def settings():
    fresh = home("fresh")
    base = fresh / ".config/ardia"
    if not MAC:
        (fresh / ".local/share/ardia-gpui").mkdir(parents=True)
    say("config path names the folder the app reads", run([CLI, "config", "path"], fresh)[1].strip() == str(base), run([CLI, "config", "path"], fresh))
    code, out, err = run([CLI, "config", "set", "tabLayout", "top"], fresh)
    written = json.loads((base / "config.json").read_text()) if (base / "config.json").exists() else None
    say("config set writes where the app reads", code == 0 and written and written["settings"]["tabLayout"] == "top", (code, out, err, written))
    say("config get reads it back", run([CLI, "config", "get", "tabLayout"], fresh)[1].strip() == "top")
    if MAC:
        return
    older = home("older")
    (older / ".local/share/ardia-gpui").mkdir(parents=True)
    folder = older / ".config/ardia/config"
    (folder / "themes").mkdir(parents=True)
    (folder / "config.json").write_text('{"settings":{"tabLayout":"top"}}')
    (folder / "themes/mine.json").write_text('{"dark":{"accent":"#d35daa"}}')
    before = {str(p): p.read_bytes() for p in sorted(folder.rglob("*")) if p.is_file()}
    code, out, err = run([CLI, "config", "path"], older)
    say("old settings are named, with the way to bring them over", str(folder) in err and "cp -rn" in err and str(folder) not in out, (code, out, err))
    code, out, err = run([CLI, "theme", "list"], older)
    say("old themes are named, with the way to bring them over", str(folder / "themes") in err and "cp -n" in err, (code, out, err))
    say("the old folder stays as it was", before == {str(p): p.read_bytes() for p in sorted(folder.rglob("*")) if p.is_file()})


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


class Local(http.server.ThreadingHTTPServer):
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "127.0.0.1", 3000


(WORK / "site").mkdir()
shutil.copy(HERE / "still.html", WORK / "site")
threading.Thread(target=Local(("127.0.0.1", 3000), functools.partial(Quiet, directory=str(WORK / "site"))).serve_forever, daemon=True).start()
STEPS = (("click", ("click", "#b"), '{"clicks":1,"keys":0,"field":"","secret":""}'), ("press", ("press", "Enter"), '{"clicks":0,"keys":1,"field":"","secret":""}'), ("fill", ("fill", "#f", "hello"), '{"clicks":0,"keys":1,"field":"hello","secret":""}'), ("password", ("fill", "#p", "hello"), '{"clicks":0,"keys":5,"field":"","secret":"hello"}'))
SEEN = "JSON.stringify({clicks:seen.clicks,keys:seen.events.keydown||0,field:document.querySelector('#f').value,secret:document.querySelector('#p').value})"


def tries(name, place, where, rounds, sessions=("shown", "hidden"), steps=STEPS):
    bad = []
    for number in range(rounds):
        for session in sessions:
            for step, args, wanted in steps:
                browse = lambda *a: run([CLI, *place, "browse", "--session", session, *a, "--json"], where, 60)
                opened = browse("open", f"http://127.0.0.1:3000/still.html?{number}{step}", *(["--show"] if session == "shown" and not number and step == steps[0][0] else []))
                code, out, err = browse(*args)
                try:
                    page = json.loads(browse("eval", SEEN)[1])["data"]["result"]
                except (ValueError, KeyError, TypeError):
                    page = "no answer"
                if code != 0 or page != wanted:
                    bad.append((session, step, code, (out or err)[:160], page, opened[0]))
    say(f"{name}: every click and text arrives once ({rounds * len(sessions) * len(steps)} tries)", not bad, bad[:4])


def profile(name):
    data = WORK / f"d-{name}"
    data.mkdir(mode=0o700)
    window = {"id": "w1", "profileId": "default", "incognito": False, "sidebarOpen": True, "createdAt": 1, "tabIds": [], "activeTabIds": {}}
    settings = {"defaultProfileId": "default", "onboardingCompleted": True, "cliControl": True, "warnBeforeQuitting": False}
    (data / "session.json").write_text(json.dumps({"version": 2, "profiles": {"default": {"id": "default", "name": "Personal", "color": "blue", "icon": None, "createdAt": 1}}, "profileOrder": ["default"], "windows": [window], "windowOrder": ["w1"], "focusedWindowId": "w1", "tabs": [], "groups": [], "splits": [], "closedTabs": [], "closedWindows": [], "closedGroups": [], "cleanedTabs": [], "settings": settings}))
    (data / "telemetry.json").write_text(json.dumps({"sharing": False, "installId": None, "decidedAt": 1, "askDoneAt": 1}))
    (data / "onboarding.json").write_text(json.dumps({"version": 1, "completedAt": 1}))
    return data


def mac_app(label):
    tag, name, sha = APPS[label]
    folder = WORK / label
    if get(f"https://github.com/ardia-browser/ardia/releases/download/{tag}/{name}", WORK / name) != sha:
        return say(f"Ardia {label} downloads", False)
    subprocess.run(["ditto", "-x", "-k", WORK / name, folder], check=True)
    data, where, log = profile(label), home(label), str(OUT / f"{label}.log")
    open(log, "w").close()
    subprocess.run(["open", "-n", "--stdout", log, "--stderr", log, "--env", f"ARDIA_DATA_DIR={data}", "--env", "ARDIA_DISABLE_UPDATE_PREWARM=1", "--env", "ARDIA_GPUI_METAL_ARCHIVE=0", str(folder / "Ardia.app"), "--args", "--disable-features=MediaRouter", "--disable-background-networking"], check=True)
    place = ["--data-dir", data]
    for _ in range(40):
        code, out, err = run([CLI, "call", "status", "--json", "--timeout", "5", *place], where, 15)
        if code == 0 and '"started"' in out:
            break
        time.sleep(1)
    else:
        return say(f"Ardia {label} answers the signed command", False, (code, out, err))
    say(f"Ardia {label} answers the signed command without a question", True)
    time.sleep(3)
    tries(f"Ardia {label}", place, where, 2)
    if label != "nightly.10":
        return
    subprocess.run(["clang", "-o", WORK / "clock", HERE / "clock.c"], check=True)
    ps = subprocess.run(["ps", "axww", "-o", "pid=,command="], capture_output=True, text=True).stdout.splitlines()
    gpu = next(line.split()[0] for line in ps if "type=gpu-process" in line and str(folder) in line)
    pulse = subprocess.Popen(["sudo", "THREAD=VizCompositor", str(WORK / "clock"), "pulse", gpu, "30", "3000", "240"])
    time.sleep(1)
    tries("late first frames", place, where, 2)
    subprocess.run(["sudo", "pkill", "-TERM", "-f", "/clock pulse"], check=False)
    pulse.wait()
    many = [f"s{n}" for n in range(10)]
    tries("ten sessions at once", place, where, 2, many, STEPS[:1])


def linux_apps():
    name = f"Ardia-{LINUX_APP}-linux-{ARCH}.tar.xz"
    base = f"https://github.com/ardia-browser/ardia/releases/download/v{LINUX_APP}/{name}"
    digest = get(base, WORK / name)
    get(base + ".sha256", WORK / (name + ".sha256"))
    if digest != (WORK / (name + ".sha256")).read_text().split()[0]:
        return say("the Linux app downloads", False)
    (WORK / "app").mkdir()
    subprocess.run(["tar", "-xJf", WORK / name, "-C", WORK / "app"], check=True)
    launcher = next(p for p in sorted((WORK / "app").rglob("bin/ardia")) if p.exists())

    def start(display, where, flags=(), **more):
        screen = subprocess.Popen(["Xvfb", f":{display}", "-screen", "0", "1280x800x24", "-nolisten", "tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1)
        env = {"PATH": "/usr/bin:/bin", "HOME": str(where), "DISPLAY": f":{display}", "XDG_SESSION_TYPE": "x11", "DO_NOT_TRACK": "1", "LANG": "C.UTF-8", **more}
        log = open(OUT / f"app-{display}.log", "w")
        app = subprocess.Popen(["dbus-run-session", "--", str(launcher), "--no-onboarding", "--ozone-platform=x11", "--password-store=basic", "--no-sandbox", *flags], env=env, stdout=log, stderr=log)
        return screen, app

    data, where = profile("linux"), home("linux")
    (where / ".config/ardia").mkdir(parents=True, mode=0o700)
    (where / ".local/share/ardia-gpui").mkdir(parents=True, mode=0o700)
    running = [start(71, where, ["--remote-debugging-port=9351", "--disable-features=MediaRouter", "--disable-background-networking"], ARDIA_DATA_DIR=str(data), ARDIA_TEST="cdpTabsVisible")]
    plain, chosen = home("plain"), home("chosen")
    for one in (plain, chosen):
        (one / ".local/share/ardia-gpui").mkdir(parents=True, mode=0o700)
    run([CLI, "config", "set", "tabLayout", "top"], chosen)
    running += [start(72, plain), start(73, chosen)]
    for _ in range(60):
        try:
            urllib.request.urlopen("http://127.0.0.1:9351/json/version", timeout=2).read()
            break
        except OSError:
            time.sleep(1)
    else:
        say("the Linux app starts", False, (OUT / "app-71.log").read_text()[-500:])
    time.sleep(5)
    tries("Ardia on Linux", ["--port", "9351"], where, 2)
    time.sleep(10)
    for display, label in ((71, "browse"), (72, "without-the-setting"), (73, "with-tabs-on-top")):
        subprocess.run(["import", "-display", f":{display}", "-window", "root", str(OUT / f"{label}.png")], check=False)
    for screen, app in running:
        app.terminate()
        screen.terminate()


jobs = [threading.Thread(target=f) for f in (installs, settings)]
[j.start() for j in jobs]
if MAC:
    parts = [threading.Thread(target=mac_app, args=(label,)) for label in APPS]
    [p.start() for p in parts]
    [p.join() for p in parts]
else:
    linux_apps()
[j.join() for j in jobs]
(OUT / "results.json").write_text(json.dumps(rows, indent=1))
failed = [r for r in rows if not r["ok"]]
print(f"{len(rows) - len(failed)} of {len(rows)} passed on {SYSTEM}")
sys.exit(1 if failed else 0)
