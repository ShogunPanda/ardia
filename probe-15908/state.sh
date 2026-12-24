set -uo pipefail
cd "$(dirname "$0")"
sw_vers -productVersion
clang -fobjc-arc -Wno-everything -framework AppKit -framework WebKit -o "$RUNNER_TEMP/p" state.m || exit 1
node -e 'const s=require("http").createServer((q,r)=>{r.setHeader("content-type","text/html");r.end("<title>"+q.url+"</title>"+q.url)});s.listen(0,"127.0.0.1",()=>console.log(s.address().port))' > "$RUNNER_TEMP/port" & s=$!
until [ -s "$RUNNER_TEMP/port" ]; do sleep 0.1; done
"$RUNNER_TEMP/p" "$(cat "$RUNNER_TEMP/port")" 2>/dev/null; echo "exit $?"
kill $s
