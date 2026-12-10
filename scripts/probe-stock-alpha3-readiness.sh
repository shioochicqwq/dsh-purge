#!/usr/bin/env bash
# Stock DSH only: no candidate plug-in, provider credentials, model runs or host writes.
set -euo pipefail
runtime=$(realpath -e "${1:?Usage: $0 /path/to/existing/0.2.3-alpha.3}")
entry=$(find "$runtime" -maxdepth 8 -path '*/@deepseek-ai/dsh/lib/bin.js' -print -quit)
[[ -n "$entry" ]] || { echo 'stock-cli=missing'; exit 2; }
node=${PROBE_NODE:-}
for x in "$runtime/node/bin/node" "$runtime/bin/node" /opt/remote-coding-mcp/isolated-current/bin/node "$(command -v node || true)"; do
  [[ -n "$node" || ! -x "$x" ]] || node="$x"
done
[[ -x "$node" ]] || { echo 'node=missing'; exit 2; }
command -v bwrap >/dev/null || { echo 'isolation=missing'; exit 2; }
# Linux dev-sg layout. No inherited environment or account, no writable bind mounts,
# no outbound network, no real user/profile home. Never retry outside isolation.
if timeout -k 2 70 bwrap --unshare-all --die-with-parent --new-session --clearenv \
  --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
  --proc /proc --dev /dev --tmpfs /tmp --dir /home --dir /home/test \
  --ro-bind "$runtime" /runtime --ro-bind "$(realpath -e "$node")" /probe-node \
  --chdir /tmp --setenv HOME /home/test --setenv DSH_HOME /tmp/dsh \
  --setenv XDG_CONFIG_HOME /tmp/config --setenv XDG_STATE_HOME /tmp/state \
  --setenv XDG_CACHE_HOME /tmp/cache --setenv DSH_TELEMETRY_DISABLED 1 \
  --setenv PATH /usr/bin:/bin /bin/bash -s -- "/runtime${entry#"$runtime"}" <<'INNER'
set -euo pipefail
entry=$1
echo 'isolation=active'
# Emit only fixed diagnostic class names, never log/output contents.
category() {
  local source=$1
  if [[ ! -s "$source" ]]; then echo silent
  elif grep -Eqi 'EADDRNOTAVAIL|ENETUNREACH|ENETDOWN' "$source"; then echo namespace-bind
  elif grep -Eqi 'EADDRINUSE' "$source"; then echo address-collision
  elif grep -Eqi 'ERR_MODULE_NOT_FOUND|Cannot find (package|module)|MODULE_NOT_FOUND' "$source"; then echo missing-module
  elif grep -Eqi 'ERR_DLOPEN_FAILED|GLIBC_[0-9]|shared (object|libraries)|wrong ELF' "$source"; then echo native-dependency
  elif grep -Eqi 'EROFS|read-only file system|EACCES|permission denied' "$source"; then echo filesystem-access
  elif grep -Eqi 'unknown (option|flag)|unexpected argument' "$source"; then echo invocation
  elif grep -Eqi 'ERR_SQLITE|unable to open database|node:sqlite' "$source"; then echo storage
  elif grep -Eqi 'profile.*(failed|missing|not found|unknown)|parse.*(config|ya?ml)' "$source"; then echo profile-config
  else echo unclassified
  fi
}
if ! version=$(/probe-node "$entry" --version 2>/tmp/version.err); then
  echo "stock-cli=failed:$(category /tmp/version.err)"
  exit 1
fi
[[ "$version" == '0.2.3-alpha.3' ]] || { echo 'stock-cli=version-mismatch'; exit 1; }
echo 'stock-cli=0.2.3-alpha.3'
if timeout -k 1 12 /probe-node "$entry" headless --dump-config >/tmp/headless.out 2>/tmp/headless.err; then
  if [[ -s /tmp/headless.out ]]; then echo 'stock-headless-config=ok'
  else echo 'stock-headless-config=empty'; fi
else echo "stock-headless-config=failed:$(category /tmp/headless.err)"; fi
if /probe-node --input-type=module -e '
  import {createServer} from "node:net";
  await new Promise((resolve, reject) => {
    const socket = createServer();
    socket.once("error", reject);
    socket.listen({host:"127.0.0.1",port:0}, () => socket.close(resolve));
  });
' >/tmp/loopback.log 2>&1; then echo 'isolated-loopback=ok'
else echo "isolated-loopback=failed:$(category /tmp/loopback.log)"; exit 1; fi
/probe-node "$entry" web --host 127.0.0.1 --port 19374 --no-open >/tmp/web.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :' EXIT
status=000; type=
for _ in $(seq 1 90); do
  status=$(curl -sS --max-time 0.5 --max-filesize 1048576 --head --output /tmp/web.headers --write-out '%{http_code}' http://127.0.0.1:19374/ 2>/dev/null || :)
  if [[ "$status" =~ ^[1-5][0-9][0-9]$ ]]; then
    printf 'stock-web-http=%s\n' "$status"
    if grep -Eiq '^content-type:[[:space:]]*text/html' /tmp/web.headers; then echo 'stock-web-content=html'; fi
    exit 0
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    if wait "$pid"; then rc=0; else rc=$?; fi
    printf 'stock-web=exited:%s:%s\n' "$rc" "$(category /tmp/web.log)"
    exit 1
  fi
  sleep .18
done
echo "stock-web=not-ready:$(category /tmp/web.log)"
exit 1
INNER
then exit 0
else
  rc=$?
  printf 'isolated-probe-exit=%s\n' "$rc" >&2
  exit "$rc"
fi
