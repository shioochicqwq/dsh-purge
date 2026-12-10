#!/usr/bin/env bash
# Official DSH install/load/remove of the existing Purge Panel's inert server entry only.
set -euo pipefail
runtime=$(realpath -e "${1:?pass existing alpha.3 runtime}")
repo=$(cd "$(dirname "$0")/.." && pwd -P)
panel="$repo/packages/purge-panel"
entry=$(find "$runtime" -maxdepth 8 -path '*/@deepseek-ai/dsh/lib/bin.js' -print -quit)
[[ -n "$entry" ]] || { echo 'official-cli=missing'; exit 2; }
node=${PROBE_NODE:-}
for x in "$runtime/node/bin/node" "$runtime/bin/node" /opt/remote-coding-mcp/isolated-current/bin/node "$(command -v node || true)"; do
  [[ -n "$node" || ! -x "$x" ]] || node="$x"
done
[[ -x "$node" ]] || { echo 'node=missing'; exit 2; }
# Mount exactly the audited server entry and registration from the checkout. No client bundle,
# main package, backend, presets, or scripts can reach this runtime.
hash_source() { sha256sum "$1" | cut -d' ' -f1; }
[[ $(hash_source "$panel/index.js") = 5b02e0bad444fe7dd2340e0446a8734ea10f3b95f943f72b9fefebdea6620d3d ]] || { echo 'panel-server=unreviewed'; exit 2; }
[[ $(hash_source "$panel/cordis.patch.yml") = a5f025257be7e6d31bdaa1f16473a840b5f9b473ef2230b93178feb58726cbc1 ]] || { echo 'panel-patch=unreviewed'; exit 2; }
scratch=(bwrap --unshare-all --die-with-parent --new-session --clearenv
  --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64
  --proc /proc --dev /dev --tmpfs /tmp --dir /home --dir /home/test
  --ro-bind "$runtime" /runtime --ro-bind "$(realpath -e "$node")" /probe-node
  --dir /reviewed --ro-bind "$panel/index.js" /reviewed/index.js
  --ro-bind "$panel/cordis.patch.yml" /reviewed/cordis.patch.yml
  --chdir /tmp --setenv HOME /home/test --setenv DSH_HOME /tmp/dsh
  --setenv XDG_CONFIG_HOME /tmp/config --setenv XDG_STATE_HOME /tmp/state
  --setenv XDG_CACHE_HOME /tmp/cache --setenv DSH_TELEMETRY_DISABLED 1
  --setenv PATH /tmp/bin:/usr/local/bin:/usr/bin:/bin)
# An already installed pnpm tree may be outside /usr or the runtime (package archives under
# those two directories are already reachable). Never download a fallback.
pnpm=$(command -v pnpm || true)
pnpm_in_runtime=
if [[ -n "${PROBE_PNPM_ENTRY:-}" ]]; then
  given=$(realpath -e "$PROBE_PNPM_ENTRY")
  [[ "$given" == */bin/pnpm.cjs || "$given" == */bin/pnpm.mjs ]] || { echo 'explicit-pnpm=unexpected-layout'; exit 2; }
  pnpm_root=$(dirname "$(dirname "$given")")
  if ! "$node" -e '
    const fs = require("node:fs");
    const p = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    if (p.name !== "pnpm" || p.version !== "12.26.0") process.exit(1);
  ' "$pnpm_root/package.json" >/dev/null 2>&1; then
    echo 'explicit-pnpm=not-pinned-12.26.0'; exit 2
  fi
  scratch+=(--ro-bind "$pnpm_root" /pinned-pnpm)
  pnpm_in_runtime=/pinned-pnpm/bin/${given##*/}
fi
if [[ -z "$pnpm_in_runtime" && -n "$pnpm" ]]; then
  pnpm=$(realpath -e "$pnpm")
  case "$pnpm" in
    /usr/*) pnpm_in_runtime="$pnpm";;
    "$runtime"/*) pnpm_in_runtime="/runtime${pnpm#"$runtime"}";;
  esac
fi
if [[ -z "$pnpm_in_runtime" ]]; then
  pnpm=$(find "$runtime" -maxdepth 9 -type f \( -path '*/pnpm/bin/pnpm.cjs' -o -path '*/pnpm/bin/pnpm.mjs' -o -path '*/@pnpm/exe/pnpm' \) -print -quit)
  [[ -z "$pnpm" ]] || pnpm_in_runtime="/runtime${pnpm#"$runtime"}"
fi
timeout -k 2 115 "${scratch[@]}" /bin/bash -s -- "/runtime${entry#"$runtime"}" "$pnpm_in_runtime" <<'INNER'
set -euo pipefail
entry=$1
selected_pnpm=$2
mkdir -p /tmp/bin /tmp/package /tmp/store
ln -s /probe-node /tmp/bin/node
if [[ -n "$selected_pnpm" ]]; then
  case "$selected_pnpm" in
    *.cjs|*.mjs|*.js) printf '#!/bin/sh\nexec /probe-node "%s" "$@"\n' "$selected_pnpm" >/tmp/bin/pnpm
      chmod 0755 /tmp/bin/pnpm;;
    *) ln -s "$selected_pnpm" /tmp/bin/pnpm;;
  esac
fi
if ! timeout 8 pnpm --version >/tmp/pnpm.version 2>/tmp/pnpm.err; then echo 'existing-pnpm=unavailable'; exit 2; fi
version=$(timeout 8 node "$entry" --version)
[[ "$version" = 0.2.3-alpha.3 ]] || { echo 'official-cli=version-mismatch'; exit 2; }
echo 'official-cli=0.2.3-alpha.3'
cp /reviewed/index.js /reviewed/cordis.patch.yml /tmp/package/
# This test-only package carries neither client export nor runtime dependencies.
cat >/tmp/package/package.json <<'JSON'
{"name":"dsh-purge-panel","version":"1.1.2","type":"module","main":"./index.js","exports":{".":"./index.js","./package.json":"./package.json"},"dsh":{"bundle":{"patch":"./cordis.patch.yml"}}}
JSON
tar -czf /tmp/audited-panel-server-only.tgz -C /tmp package
cat >/tmp/web-probe.mjs <<'JS'
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
const [entry, expected] = process.argv.slice(2);
const base = pathToFileURL(entry);
const resolver = createRequire(base);
const { loadLayeredEnv } = await import(pathToFileURL(resolver.resolve('@deepseek-ai/dsh-app-boot')));
const { runProfile } = await import(new URL('./profile-boot.js', base));
const { ctx, shutdown } = await runProfile({
  environment: loadLayeredEnv('dsh'), profile: 'web', patchFiles: [],
  args: ['--host', '127.0.0.1', '--port', '19374', '--no-open'],
});
let failure;
try {
  let response;
  for (let n = 0; n < 25; n++) {
    try { response = await fetch('http://127.0.0.1:19374/', {signal: AbortSignal.timeout(350), redirect:'manual'}); break; }
    catch { await new Promise((resolve) => setTimeout(resolve, 160)); }
  }
  assert.equal(response?.status, 401, 'unauthenticated official Web must remain protected');
  await response.body?.cancel();
  const loader = ctx.get('loader');
  assert(loader, 'official Loader unavailable');
  const rows = Array.from(loader.entries()).filter((item) => item.options.name === 'dsh-purge-panel');
  if (expected === 'active') {
    assert.equal(rows.length, 1, 'reviewed server not composed once');
    assert.equal(rows[0].fiber?.state, 2, 'reviewed server did not reach Cordis ACTIVE');
  } else assert.equal(rows.length, 0, 'reviewed server still in profile');
  console.log('loader=' + expected + ';web-anonymous=401');
} catch (error) {
  failure = error;
} finally {
  await shutdown.shutdown(failure ? 1 : 0);
}
if (failure) throw failure;
JS
run_web() {
  local phase=$1 state=$2 summary
  if timeout -k 2 18 node /tmp/web-probe.mjs "$entry" "$state" >/tmp/web-"$phase".log 2>&1; then
    summary=$(grep -xF "loader=$state;web-anonymous=401" "/tmp/web-$phase.log")
    printf '%s:%s\n' "$phase" "$summary"
  else
    printf '%s=failed:' "$phase"
    grep -Eo 'reviewed server not composed once|reviewed server did not reach Cordis ACTIVE|reviewed server still in profile|official Loader unavailable|unauthenticated official Web must remain protected|ERR_MODULE_NOT_FOUND|EACCES|EADDRINUSE' "/tmp/web-$phase.log" | head -1 || echo unclassified
    exit 1
  fi
}
cli() {
  local phase=$1; shift
  if timeout -k 2 20 node "$entry" plugin --profile web "$@" >"/tmp/cli-$phase.log" 2>&1; then echo "cli-$phase=ok"
  else
    printf 'cli-%s=failed:' "$phase"
    grep -Eo 'ERR_PNPM_[A-Z0-9_]+|pnpm was not found|ERR_MODULE_NOT_FOUND|EACCES|EROFS' "/tmp/cli-$phase.log" | head -1 || echo unclassified
    exit 1
  fi
}
run_web baseline absent
profile="$DSH_HOME/profiles/web"
cp -a "$profile" /tmp/profile-before
cli install add /tmp/audited-panel-server-only.tgz --offline --ignore-scripts --store-dir /tmp/store
run_web installed active
cli uninstall remove dsh-purge-panel --offline --ignore-scripts --store-dir /tmp/store
run_web uninstalled absent
# Explicit fixture profile rollback to pre-install snapshot, not Purge's whole-package rollback.
mv "$profile" /tmp/profile-after-uninstall
cp -a /tmp/profile-before "$profile"
cmp /tmp/profile-before/package.json "$profile/package.json"
run_web restored absent
echo 'candidate-full-plugin=not-loaded; candidate-client=not-loaded'
INNER
