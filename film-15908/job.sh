set -uo pipefail
side=$1; out=film-15908/out-$side; mkdir -p "$out"; sw_vers -productVersion
( command -v ffmpeg >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install ffmpeg > "$RUNNER_TEMP/brew.log" 2>&1 ) & tools=$!
if [ "$side" = before ]; then git apply -R film-15908/fix.patch || exit 4; fi
echo "fix in the source: $(grep -rlc 'fn forget_history_pages' crates/ardia-webkit/src | wc -l)"
export ARDIACORE_ENGINE_TABLE="$PWD/film-15908/engine.tsv"
scripts/build-gpui-macos.sh --out "$RUNNER_TEMP/$side" > "$RUNNER_TEMP/build.log" 2>&1 || { tail -60 "$RUNNER_TEMP/build.log"; exit 3; }
wait $tools; command -v ffmpeg || { tail -20 "$RUNNER_TEMP/brew.log"; exit 5; }
node film-15908/film.mjs "$side" "$(ls -d "$RUNNER_TEMP/$side"/*.app | head -1)" "$out" "${2:-}"; code=$?; ls -la "$out"; exit $code
