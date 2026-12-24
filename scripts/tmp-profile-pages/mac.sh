#!/bin/bash
set -u
V=$1; shift
ROOT=$PWD; OUT=$ROOT/profile-pages-out/$V; B=$(mktemp -d)
mkdir -p "$OUT"; sw_vers | tr '\n' ' '; uname -m
if [ "$V" = both ]; then VS="0.2.52 0.2.53-nightly.10"; else VS=$V; fi
if [ "$V" = main ]; then
  ( mkdir -p "$B/main"; scripts/build-gpui-macos.sh --strict-engine --out "$B/main" > "$OUT/build.log" 2>&1; echo "build exit $?"; tail -n 15 "$OUT/build.log"; find "$B/main" -maxdepth 3 -name '*.app' ) &
else for v in $VS; do ( mkdir -p "$B/$v" && cd "$B/$v" && curl -sfLO "https://github.com/ardia-browser/ardia/releases/download/v$v/Ardia-$v.zip" && ditto -xk "Ardia-$v.zip" . && codesign --verify --deep "$(ls -d "$PWD"/*.app)" && echo "$v signed" ) & done; fi
( mkdir -p "$B/cli" && cd "$B/cli" && node -e 'const p=JSON.parse(require("fs").readFileSync(process.argv[1])).plugins.find(x=>x.name=="cli"),a=p.artifacts["macos-arm64-standalone"];console.log(p.release+"/"+a.file, a.file, a.sha256)' "$ROOT/apps/browser/official-plugins.json" > a && read -r u f s < a && curl -sfLO "$u" && echo "$s  $f" | shasum -a 256 -c && tar -xzf "$f" ) &
wait
app() { find "$B/$1" -maxdepth 3 -name "*.app" -prune | head -1; }
if [ "$V" = both ]; then node scripts/release/quick-profiles.mjs "$(app 0.2.53-nightly.10)" "$(app 0.2.52)" --rounds 5; echo "exit $?"; exit 0; fi
node scripts/tmp-profile-pages/repro.mjs "$(app "$V")" "$(find "$B/cli" -type f -name ardia -path '*/bin/*' | head -1)" "$OUT" "$@" | sed "s/^/$V /"
exit 0
