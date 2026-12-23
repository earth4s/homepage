#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'if [[ -d $tmp/root ]]; then sudo rm -rf -- "$tmp/root"; fi; rm -rf -- "$tmp"' EXIT
systemd-analyze verify "$PWD/packaging/homepage.service"
spec=packaging/homepage.spec
grep -q '^User=homepage$' packaging/homepage.service
grep -q '^HOSTNAME=127.0.0.1$' packaging/homepage.sysconfig
mkdir -p "$tmp/bin"
cat > "$tmp/bin/systemctl" <<'SH'
#!/bin/sh
echo "$*" >> "$CALLS"
SH
chmod +x "$tmp/bin/systemctl"
export CALLS=$tmp/calls
sed -n '/^%post$/,/^%preun$/{ /^%/!p; }' "$spec" | sed "s|/run/systemd/system|$tmp/live|g" > "$tmp/post"
check_post() {
  : > "$CALLS"
  PATH="$tmp/bin:$PATH" sh "$tmp/post" "$1"
  [[ $(<"$CALLS") == "$2" ]]
}
check_post 1 '--root=/ enable homepage.service'
check_post 2 ''
mkdir "$tmp/live"
check_post 1 $'daemon-reload\nenable --now homepage.service'
check_post 2 $'daemon-reload\ntry-restart homepage.service'
echo "Service start and upgrade checks passed"
[[ ${1:-} == --rpm ]] || exit 0
mkdir -p "$tmp"/{root,SOURCES,payload/src/skeleton,payload/.next/cache}
cp packaging/homepage.{service,sysconfig} "$tmp/SOURCES/"
echo License > "$tmp/SOURCES/LICENSE"
install_fixture() {
  echo "server $1" > "$tmp/payload/server.js"
  echo "default $1" > "$tmp/payload/src/skeleton/settings.yaml"
  echo "# $1" >> "$tmp/SOURCES/homepage.sysconfig"
  tar -czf "$tmp/SOURCES/homepage-payload.tar.gz" -C "$tmp/payload" .
  rpmbuild --quiet -bb --define "_topdir $tmp" --define "homepage_version 1.0.0" \
    --define "homepage_release $1" "$spec"
  sudo rpm --root "$tmp/root" --nodeps --noscripts -U "$tmp"/RPMS/*/homepage-1.0.0-"$1".*.rpm
}
install_fixture 1
app=$tmp/root/usr/lib/homepage
etc=$tmp/root/etc
[[ $(readlink "$app/.next/cache") == /var/cache/homepage ]]
[[ $(sudo stat -c %a "$etc/sysconfig/homepage") == 600 ]]
[[ $(sudo stat -c %a "$etc/homepage/settings.yaml") == 640 ]]
echo custom | sudo tee "$etc/homepage/settings.yaml" "$etc/sysconfig/homepage" >/dev/null
install_fixture 2
[[ $(<"$app/server.js") == 'server 2' ]]
for path in "$etc/homepage/settings.yaml" "$etc/sysconfig/homepage"; do
  [[ $(sudo cat "$path") == custom ]]
  sudo test -f "$path.rpmnew"
done
sudo rpm --root "$tmp/root" --nodeps --noscripts -e homepage
[[ ! -e $app/server.js && $(sudo cat "$etc/homepage/settings.yaml.rpmsave") == custom ]]
echo "RPM install, upgrade, modified configuration and removal checks passed"
