#!/usr/bin/env bash
# Run the actual installed files as the unprivileged runner in an isolated RPM root.
set -euo pipefail
rpmfile=$(realpath "$1")
tmp=$(mktemp -d)
root=$tmp/root
mkdir "$root"
cleanup() {
  if [[ -n ${server:-} ]]; then kill "$server" 2>/dev/null || :; wait "$server" || :; fi
  if [[ -f $tmp/server.log ]]; then tail -40 "$tmp/server.log"; fi
  sudo rm -rf -- "$tmp"
}
trap cleanup EXIT
sudo rpm --root "$root" --nodeps --noscripts -U "$rpmfile"
app=$root/usr/lib/homepage
conf=$root/etc/homepage
[[ $(readlink "$app/.next/cache") == /var/cache/homepage ]]
sudo rm "$app/.next/cache"
mkdir "$tmp/cache"
sudo ln -s "$tmp/cache" "$app/.next/cache"
sudo chgrp -R "$(id -gn)" "$conf"
[[ ! -w $conf && ! -w $app && -r $conf/settings.yaml ]]
export PORT=33001 HOSTNAME=127.0.0.1 HOMEPAGE_CONFIG_DIR="$conf"
export NODE_ENV=production LOG_TARGETS=stdout NEXT_TELEMETRY_DISABLED=1
cd "$app"
node server.js > "$tmp/server.log" 2>&1 &
server=$!
url="http://127.0.0.1:$PORT"
for i in {1..50}; do
  kill -0 "$server"
  if [[ $(curl -fs --max-time 3 "$url/api/healthcheck" || :) == up ]]; then break; fi
  sleep 1
done
[[ $(curl -fsS "$url/api/healthcheck") == up ]]
[[ $(curl -sS -o /dev/null -w '%{http_code}' -H 'Host: invalid.example' "$url/api/healthcheck") == 400 ]]
curl -fsS "$url/api/validate" | jq -e '. == []'
curl -fsS "$url/" > "$tmp/dashboard"
grep -q '__NEXT_DATA__' "$tmp/dashboard"
curl -fsS "$url/locales/en/common.json" >/dev/null
asset=$(find .next/static -name '*.js' -print -quit)
curl -fsS "$url/_next/${asset#.next/}" >/dev/null
echo "Installed RPM passed dashboard, host, configuration, locale and static asset checks"
