#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
export LC_ALL=C
die() { echo "Publication stopped. $*" >&2; exit 1; }
[[ ${GITHUB_REPOSITORY:-} == earth4s/homepage && ${GITHUB_REF:-} == refs/heads/rpm ]] ||
  die "Signing is restricted to earth4s/homepage rpm"
[[ ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ]]
[[ ${REQUESTED_CHANNEL:-} == stable ]] || die "Public publication accepts only Stable"
# Do not pass the Actions secrets through to git, gh, rpm or other child processes.
secret=${RPM_GPG_PRIVATE_KEY:-}
passphrase=${RPM_GPG_PASSPHRASE:-}
unset RPM_GPG_PRIVATE_KEY RPM_GPG_PASSPHRASE
primary=${RPM_GPG_FINGERPRINT^^}
signer=${RPM_GPG_SUBKEY_FINGERPRINT^^}
PREVIOUS_SIGNER=${PREVIOUS_SIGNER:-}
scripts=$(cd "$(dirname "$0")" && pwd)
source "$scripts/signing.sh"
incoming=$(realpath "${1:?build artifacts directory}")
repo=$(realpath "${2:?rpm-builds checkout}")
test_only=false
if (( $# > 2 )); then
  [[ $# == 3 && $3 == --test-signing ]] || die "Invalid signing option"
  test_only=true
fi
work=$(mktemp -d)
export GNUPGHOME="$work/gnupg"
trap 'gpgconf --kill all || :; rm -rf "$work"' EXIT

# Accept the named artifact's flat layout or the original nested layout.
# Reject Nightly or conflicting layouts before any signing or publication.
[[ ! -e $incoming/rpm-nightly && ! -L $incoming/rpm-nightly ]] || die "Unexpected Nightly artifact"
if [[ -f $incoming/channel ]]; then
  [[ ! -e $incoming/rpm-stable && ! -L $incoming/rpm-stable ]] || die "Mixed artifact layouts"
  [[ $(<"$incoming/channel") == stable ]] || die "Expected a Stable artifact"
  mkdir "$work/incoming"
  ln -s "$incoming" "$work/incoming/rpm-stable"
  incoming="$work/incoming"
fi
[[ -f $incoming/rpm-stable/channel && $(<"$incoming/rpm-stable/channel") == stable ]] ||
  die "No completed Stable build artifact"
source_sha=$(<"$incoming/rpm-stable/source-commit")
[[ $source_sha =~ ^[a-f0-9]{40}$ ]] || die "Invalid upstream commit"
if $test_only; then
  unset GH_TOKEN GITHUB_TOKEN
  # Preserve rotation checks while keeping the published checkout untouched.
  mkdir "$work/preview"
  for entry in keys stable; do
    if [[ -e $repo/$entry ]]; then cp -a "$repo/$entry" "$work/preview/"; fi
  done
  repo="$work/preview"
elif [[ $GITHUB_EVENT_NAME == schedule && -z $primary$signer$secret$passphrase &&
      ! -e $repo/keys && ! -e $repo/stable && ! -e $repo/nightly ]]; then
  echo "::notice::Builds are available as artifacts. Configure rpm-signing to start publishing."
  exit 0
fi
# Check the existing checkout before prepare_signer changes its public certificate.
if [[ -f $repo/stable/latest-release ]]; then
  if [[ $(<"$repo/stable/source-url") == "$(<"$incoming/rpm-stable/source-url")" ]]; then
    [[ $(<"$repo/stable/source-commit") == "$source_sha" ]] || die "Published upstream tag moved"
  fi
  old_primary=$(<"$repo/keys/FINGERPRINT")
  old_signer=$old_primary
  if [[ -f $repo/keys/SIGNING-FINGERPRINT ]]; then old_signer=$(<"$repo/keys/SIGNING-FINGERPRINT"); fi
  python3 "$scripts/release-policy.py" "$(<"$repo/stable/latest-release")" "$(<"$repo/stable/source-url")" \
    "$(<"$incoming/rpm-stable/release-tag")" "$(<"$incoming/rpm-stable/source-url")" \
    "$old_primary" "$old_signer" "$primary" "$signer"
fi
prepare_signer "$repo/keys"

prepare_channel() {
  local channel=$1 input=$incoming/rpm-$1 dir=$work/$1
  local tag source_url arch rpmfile files version release expected_tag
  [[ $(<"$input/channel") == "$channel" ]]
  tag=$(<"$input/release-tag")
  source_url=$(<"$input/source-url")
  [[ $tag =~ ^v[0-9]+(\.[0-9]+){1,3}(-[1-9][0-9]*)?$ ]]
  [[ $source_url =~ ^https://github\.com/gethomepage/homepage/tree/[A-Za-z0-9.-]+$ ]]
  # Version-only tags are immutable. Rebuilds and rotation use a higher RPM release.
  # Reusing an existing tag still requires every asset to pass configured-signer checks.
  mkdir -p "$dir/rpms"
  if ! $test_only && gh release view "$tag" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    gh release download "$tag" -R "$GITHUB_REPOSITORY" -p '*.rpm' -D "$dir/rpms"
  else
    cp "$input"/*.rpm "$dir/rpms/"
    touch "$dir/new-release"
  fi
  files=("$dir/rpms/"*.rpm)
  [[ ${#files[@]} == 2 ]] || die "Expected two RPMs for $channel"
  for arch in x86_64 aarch64; do
    files=("$dir/rpms/"*."$arch".rpm)
    [[ ${#files[@]} == 1 && -f ${files[0]} ]]
    rpmfile=${files[0]}
    [[ $(basename "$rpmfile") =~ ^homepage-[A-Za-z0-9._+-]+\.rpm$ ]]
    [[ $(rpm --dbpath "$work/rpmdb" -qp --queryformat '%{NAME} %{ARCH}' "$rpmfile") == "homepage $arch" ]]
    if [[ -f $dir/new-release ]]; then
      rpmsign --define "_gpg_name $signer!" --define "__gpg /usr/bin/gpg" --addsign "$rpmfile"
    fi
    read -r version release < <(rpm --dbpath "$work/rpmdb" -qp --queryformat '%{VERSION} %{RELEASE}\n' "$rpmfile")
    [[ $version =~ ^[0-9]+(\.[0-9]+){1,3}$ && $release =~ ^[1-9][0-9]*$ ]] || die "Invalid RPM version or release"
    [[ ${source_url##*/} == "v$version" ]] || die "RPM version and upstream source disagree"
    expected_tag="v$version"
    if [[ $release != 1 ]]; then expected_tag+="-$release"; fi
    [[ $tag == "$expected_tag" ]] || die "Release tag and RPM version disagree"
    [[ $(basename "$rpmfile") == "homepage-$version-$release.$arch.rpm" ]] || die "Unexpected RPM filename"
    verify_package "$rpmfile"
    mkdir -p "$dir/$arch"
    cp "$rpmfile" "$dir/$arch/"
    createrepo_c --general-compress-type gz --baseurl "https://github.com/$GITHUB_REPOSITORY/releases/download/$tag/" "$dir/$arch"
    python3 - "$dir/$arch/repodata" "https://github.com/$GITHUB_REPOSITORY/releases/download/$tag/" "$(basename "$rpmfile")" <<'PYMETA'
import gzip, pathlib, sys, xml.etree.ElementTree as ET
root = pathlib.Path(sys.argv[1])
ns = {'r': 'http://linux.duke.edu/metadata/repo', 'c': 'http://linux.duke.edu/metadata/common'}
repomd = ET.parse(root / 'repomd.xml')
loc = repomd.find(".//r:data[@type='primary']/r:location", ns)
assert loc is not None
primary = root / pathlib.Path(loc.attrib['href']).name
with gzip.open(primary, 'rb') as f:
    entry = ET.parse(f).find('.//c:location', ns)
assert entry is not None and entry.attrib.get('href') == sys.argv[3]
assert entry.attrib.get('{http://www.w3.org/XML/1998/namespace}base') == sys.argv[2]
PYMETA
    sign_metadata "$dir/$arch/repodata/repomd.xml"
    echo "Verified $channel $arch RPM and repomd.xml signatures"
    mkdir -p "$repo/$channel/$arch"
    rm -rf "$repo/$channel/$arch/repodata"
    cp -a "$dir/$arch/repodata" "$repo/$channel/$arch/"
  done
  printf '%s\n' "$tag" > "$repo/$channel/latest-release"
  printf '%s\n' "$source_url" > "$repo/$channel/source-url"
  echo "$source_sha" > "$repo/$channel/source-commit"
  cat > "$repo/homepage-$channel.repo" <<REPO
[homepage-$channel]
name=321st Homepage $channel
baseurl=https://rpm.321st.dev/homepage/$channel/\$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://rpm.321st.dev/homepage/keys/RPM-GPG-KEY-321st
sslverify=1
REPO
  # A direct GitHub mirror is usable even before the next website refresh.
  sed 's|https://rpm.321st.dev/homepage/|https://raw.githubusercontent.com/earth4s/homepage/rpm-builds/|g' \
    "$repo/homepage-$channel.repo" > "$repo/homepage-github.repo"
  if ! $test_only; then
    git -C "$repo" add -- keys "$channel" "homepage-$channel.repo" homepage-github.repo
  fi
}

# Verify both packages and repository signatures before creating a public Release.
prepare_channel stable
gpgconf --kill all
rm -rf "$GNUPGHOME"
if $test_only; then
  echo "Signing test passed for stable. No release or repository update."
  exit 0
fi
if [[ -f $work/stable/new-release ]]; then
  tag=$(<"$repo/stable/latest-release")
  source_url=$(<"$repo/stable/source-url")
  gh release create "$tag" "$work/stable/rpms/"*.rpm -R "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --latest=false \
    --title "Homepage ${source_url##*/}" --notes "Unofficial Homepage RPMs for x86_64 and aarch64 (ARM64). [Upstream source](https://github.com/gethomepage/homepage/tree/$source_sha) · [Packaging source](https://github.com/$GITHUB_REPOSITORY/tree/$GITHUB_SHA)"
fi
if ! git -C "$repo" diff --cached --quiet; then
  git -C "$repo" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m "Publish stable RPM metadata signed by $signer"
  git -C "$repo" push origin HEAD:rpm-builds
fi
