set -uo pipefail
sw_vers -productVersion
cd "$(dirname "$0")/.."
curl -fsSL -o "$RUNNER_TEMP/a.zip" https://github.com/ardia-browser/ardia/releases/download/v0.2.53-nightly.10/Ardia-0.2.53-nightly.10.zip || exit 3
mkdir "$RUNNER_TEMP/a" && ditto -xk "$RUNNER_TEMP/a.zip" "$RUNNER_TEMP/a"
app=$(ls -d "$RUNNER_TEMP"/a/*.app | head -1); echo "$app"
node probe-15908/app.mjs "$app" webkit & a=$!
node probe-15908/app.mjs "$app" chromium & b=$!
wait $a; x=$?; wait $b; y=$?; exit $((x + y))
