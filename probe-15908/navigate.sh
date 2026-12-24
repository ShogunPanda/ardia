set -uo pipefail
cd "$(dirname "$0")"
sw_vers -productVersion
clang -fobjc-arc -Wno-everything -framework AppKit -framework WebKit -o "$RUNNER_TEMP/p" navigate.m || exit 1
node server.js > "$RUNNER_TEMP/port" & s=$!
until [ -s "$RUNNER_TEMP/port" ]; do sleep 0.1; done
"$RUNNER_TEMP/p" "$(cat "$RUNNER_TEMP/port")" 2>"$RUNNER_TEMP/err" | sort | uniq -c; echo "exit ${PIPESTATUS[0]}"; grep -iE "exception|unrecognized" "$RUNNER_TEMP/err" | head -5
kill $s
