#!/usr/bin/env bash
# Run on a native runner with a clean checkout of the resolved upstream commit.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=${UPSTREAM_TAG:?}
sha=${UPSTREAM_SHA:?}
release=${RPM_PACKAGING_RELEASE:-1}
arch=$(uname -m)
[[ $arch == x86_64 || $arch == aarch64 ]]
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $release =~ ^[1-9][0-9]*$ ]]
[[ $sha =~ ^[0-9a-f]{40}$ && $(git -C upstream rev-parse HEAD) == "$sha" ]]
[[ $(jq -r '.version' upstream/package.json) == "${tag#v}" ]]
[[ $(node -p 'process.versions.node.split(".")[0]') == 24 && $(pnpm -v) == 10.* ]]
top=$(mktemp -d)
trap 'rm -rf "$top"' EXIT
mkdir -p "$top/SOURCES" "$top/payload" out
export NEXT_TELEMETRY_DISABLED=1
(
  cd upstream
  mkdir -p config
  pnpm install --frozen-lockfile
  if [[ $arch == x86_64 ]]; then pnpm lint; pnpm test; fi
  NEXT_PUBLIC_VERSION="$tag" NEXT_PUBLIC_REVISION="$sha" \
    NEXT_PUBLIC_BUILDTIME="$(git show -s --format=%cI HEAD)" pnpm run build
  cp -a .next/standalone/. "$top/payload/"
  mkdir -p "$top/payload/.next/static" "$top/payload/public" "$top/payload/src/skeleton"
  cp -a .next/static/. "$top/payload/.next/static/"
  cp -a public/. "$top/payload/public/"
  cp -a src/skeleton/. "$top/payload/src/skeleton/"
  cp LICENSE "$top/SOURCES/"
)
rm -rf "$top/payload/config" "$top/payload/.next/cache"
python3 scripts/check-bundle.py "$top/payload" "$arch"
tar -czf "$top/SOURCES/homepage-payload.tar.gz" -C "$top/payload" .
cp packaging/homepage.{service,sysconfig} "$top/SOURCES/"
rpmbuild -bb --quiet --define "_topdir $top" --define "homepage_version ${tag#v}" \
  --define "homepage_release $release" packaging/homepage.spec
rpmfile="homepage-${tag#v}-$release.$arch.rpm"
cp "$top/RPMS/$arch/$rpmfile" out/
rpm -qip "out/$rpmfile"
rpm -qpR "out/$rpmfile"
bash tests/smoke.sh "out/$rpmfile"
