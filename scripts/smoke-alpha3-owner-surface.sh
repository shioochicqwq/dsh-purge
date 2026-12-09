#!/usr/bin/env bash
# Inert, no-model official alpha.3 CLI/owner-route check. Not full plugin acceptance.
set -euo pipefail
rt=$(realpath -e "${1:?pass existing standalone DSH runtime directory}")
repo=$(cd "$(dirname "$0")/.." && pwd -P)
entry=$(find "$rt" -maxdepth 8 -path '*/@deepseek-ai/dsh/lib/bin.js' -print -quit)
[[ -n "$entry" ]] || { echo "missing installed official CLI"; exit 2; }
deps=$(dirname "$(dirname "$(dirname "$(dirname "$entry")")")")
node=${PROBE_NODE:-}
for x in "$rt/node/bin/node" "$rt/bin/node" /opt/remote-coding-mcp/isolated-current/bin/node "$(command -v node || true)"; do
  [[ -n "$node" || ! -x "$x" ]] || node="$x"
done
[[ -x "$node" ]] || { echo "missing existing Node"; exit 2; }
# Never fall back to a host daemon or an unisolated run. No external network or real homes.
isolate=(bwrap --unshare-all --die-with-parent --new-session --clearenv --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64 --proc /proc --dev /dev --tmpfs /tmp --dir /home --dir /home/test --ro-bind "$rt" /runtime --ro-bind "$(realpath -e "$node")" /probe-node --dir /candidate --ro-bind "$repo/lib" /candidate/lib --ro-bind "$repo/package.json" /candidate/package.json --symlink "/runtime${deps#"$rt"}" /candidate/node_modules --chdir /tmp --setenv HOME /home/test --setenv DSH_HOME /tmp/dsh --setenv DSH_TELEMETRY_DISABLED 1 --setenv PATH /usr/bin:/bin)
timeout -k 2 82 "${isolate[@]}" /bin/bash -s -- "/runtime${entry#"$rt"}" <<'INNER'
set -euo pipefail
entry=$1
version=$(/probe-node "$entry" --version)
[[ "$version" == "0.2.3-alpha.3" ]] || { echo "unexpected CLI version: $version"; exit 2; }
echo "official-cli=$version"
mkdir -p "$DSH_HOME/profiles/web/node_modules"
ln -s /candidate "$DSH_HOME/profiles/web/node_modules/dsh-purge-community"
cat >/tmp/inert.yml <<'YAML'
- insert:
    - id: purge-compat-inert
      name: dsh-purge-community
      config:
        enabled: false
        autoApplyOnStart: false
        autoUpdateOnStart: false
        autoRevertOnMissing: false
        autoRetry: false
        autoContinue: false
        hooksDenyBypass: false
        capabilityProtocol: false
YAML
/probe-node "$entry" headless --help >/tmp/headless.help 2>&1
grep -iq 'headless\|prompt' /tmp/headless.help
echo "headless-help=ok"
# Do not load the bundled presets or host patch actions. This mounts only the inert main module.
runweb(){ /probe-node "$entry" web "$@" --host 127.0.0.1 --port 19374 --no-open >/tmp/web.log 2>&1 & pid=$!; }
stopweb(){ kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; }
waitweb(){
  for _ in $(seq 1 100); do
    if curl -fsS --max-time 1 'http://127.0.0.1:19374/' -o /tmp/index 2>/dev/null; then return 0; fi
    kill -0 "$pid" 2>/dev/null || { echo "web process exited; inspect sanitized diagnostics separately"; return 1; }
    sleep .15
  done
  echo "web did not become ready"; return 1
}
trap '[[ -z "${pid:-}" ]] || stopweb' EXIT
runweb; waitweb
base=$(curl -sS --max-time 3 -o /tmp/baseline -w '%{http_code}' 'http://127.0.0.1:19374/dsh-purge/community')
stopweb; pid=
runweb --patch /tmp/inert.yml; waitweb
code=$(curl -sS --max-time 3 -o /tmp/probe -w '%{http_code}' 'http://127.0.0.1:19374/dsh-purge/community')
printf 'baseline=%s candidate=%s\n' "$base" "$code"
[[ "$code" == 401 || "$code" == 403 ]] && ! cmp -s /tmp/baseline /tmp/probe && grep -Eqi 'Host owner (authentication|access) required' /tmp/probe || { echo 'no evidence of candidate-specific owner denial'; exit 1; }
echo "inert-plugin-owner-route=pass; full plugin and authenticated UI untested"
INNER
