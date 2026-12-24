set -uo pipefail
cd "$(dirname "$0")/.."; out=film-15908/out; mkdir -p $out; sw_vers -productVersion
curl -fsSL -o "$RUNNER_TEMP/a.zip" https://github.com/ardia-browser/ardia/releases/download/v0.2.53-nightly.10/Ardia-0.2.53-nightly.10.zip || exit 3
mkdir "$RUNNER_TEMP/a" && ditto -xk "$RUNNER_TEMP/a.zip" "$RUNNER_TEMP/a"
node film-15908/film.mjs nightly "$(ls -d "$RUNNER_TEMP"/a/*.app | head -1)" $out "${1:-down,down,space}"; ls -la $out
