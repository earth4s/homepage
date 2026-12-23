#!/usr/bin/env bash
# Exercise the real signing path with temporary keys, a local bare remote and a fake gh.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
export GNUPGHOME="$tmp/offline"
trap 'gpgconf --kill all || :; rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -m 700 offline bin releases
export PATH="$tmp/bin:$PATH" RELEASES="$tmp/releases"
unset GH_TOKEN GITHUB_TOKEN
export GITHUB_REPOSITORY=earth4s/homepage GITHUB_REF=refs/heads/rpm GITHUB_EVENT_NAME=workflow_dispatch
export REQUESTED_CHANNEL=stable
export GITHUB_SHA=1111111111111111111111111111111111111111
git init -q --bare remote
git init -q -b rpm-builds published
git -C published remote add origin "$tmp/remote"
git -C published -c user.name=Example -c user.email=test@example.invalid commit -q --allow-empty -m Initial
cat > bin/gh <<'GH'
#!/usr/bin/env bash
set -eu
[[ $1 == release ]]
touch "$RELEASES/gh-called"
case "$2" in
  view) test -d "$RELEASES/$3" ;;
  create) mkdir "$RELEASES/$3"; cp "$4" "$5" "$RELEASES/$3/" ;;
  download) cp "$RELEASES/$3/"*.rpm "${!#}/" ;;
  *) exit 2 ;;
esac
GH
chmod 700 bin/gh
mkdir -p incoming/rpm-stable
echo stable > incoming/rpm-stable/channel
echo "$GITHUB_SHA" > incoming/rpm-stable/source-commit
echo v1.0 > incoming/rpm-stable/release-tag
echo https://github.com/gethomepage/homepage/tree/v1.0 > incoming/rpm-stable/source-url
cat > fixture.spec <<'SPEC'
Name: homepage
Version: 1.0
Release: %{fixture_release}
Summary: Signing test
License: MIT
%description
Disposable signing fixture.
%install
mkdir -p %{buildroot}/usr/share/homepage
echo test > %{buildroot}/usr/share/homepage/test
%files
/usr/share/homepage/test
SPEC
build_fixture() {
  local release=$1 arch tag=v1.0
  rm -f incoming/rpm-stable/*.rpm
  for arch in x86_64 aarch64; do
    rpmbuild --quiet -bb --target "$arch" --define "_topdir $tmp/build" --define "fixture_release $release" fixture.spec
    cp "build/RPMS/$arch/homepage-1.0-$release.$arch.rpm" incoming/rpm-stable/
  done
  if [[ $release != 1 ]]; then tag+="-$release"; fi
  printf '%s\n' "$tag" > incoming/rpm-stable/release-tag
}
build_fixture 1

password="disposable pass $(openssl rand -hex 12)"
offline() { gpg --batch --pinentry-mode loopback --passphrase-fd 3 "$@" 3<<<"$password"; }
new_primary() {
  offline --quick-generate-key "$1 <test@example.invalid>" rsa2048 cert 1d
  RPM_GPG_FINGERPRINT=$(gpg --with-colons --list-keys "$1" | awk -F: '$1=="fpr" && !p {print $10; p=1}')
  export RPM_GPG_FINGERPRINT
}
new_subkey() {
  offline --quick-add-key "$RPM_GPG_FINGERPRINT" rsa2048 sign 1d
  RPM_GPG_SUBKEY_FINGERPRINT=$(gpg --with-colons --list-keys "$RPM_GPG_FINGERPRINT" | awk -F: '$1=="fpr" {s=$10} END {print s}')
  RPM_GPG_PRIVATE_KEY=$(offline --armor --export-secret-subkeys "$RPM_GPG_SUBKEY_FINGERPRINT!")
  export RPM_GPG_SUBKEY_FINGERPRINT RPM_GPG_PRIVATE_KEY
}
publish() { bash "$root/scripts/publish-rpm.sh" incoming published; }
reject() {
  local before
  before=$(git -C published rev-parse HEAD)
  if publish > reject.log 2>&1; then echo "Unexpected success: $1"; exit 1; fi
  [[ $before == "$(git -C published rev-parse HEAD)" ]]
  # Each failed Actions run starts with a fresh checkout. Do the same here,
  # including certificate changes made before a later validation failure.
  git -C published reset --hard "$before" >/dev/null
  git -C published clean -fd >/dev/null
  echo "Correctly rejected $1"
}
export RPM_GPG_PASSPHRASE="$password"
GITHUB_EVENT_NAME=schedule RPM_GPG_PRIVATE_KEY='' RPM_GPG_PASSPHRASE='' RPM_GPG_FINGERPRINT='' RPM_GPG_SUBKEY_FINGERPRINT='' publish
[[ ! -d published/keys ]]
password=''
new_primary "Unprotected fixture"
new_subkey
reject "unprotected signing subkey"
grep -q 'passphrase-protected subkey in the original export' reject.log
password="$RPM_GPG_PASSPHRASE"
new_primary "First fixture"
new_subkey
GITHUB_REF=refs/heads/develop reject "wrong branch"
RPM_GPG_PASSPHRASE='' reject "empty passphrase"
RPM_GPG_PASSPHRASE='wrong' reject "wrong passphrase"
RPM_GPG_FINGERPRINT="$GITHUB_SHA" reject "wrong primary"
RPM_GPG_SUBKEY_FINGERPRINT="$GITHUB_SHA" reject "wrong subkey"
RPM_GPG_PRIVATE_KEY=$(offline --armor --export-secret-keys "$RPM_GPG_FINGERPRINT") reject "private primary"
[[ -z $(ls -A releases) ]]
# Downloading the named artifact extracts it flat. Verify the signing test leaves no state.
before=$(git -C published rev-parse HEAD)
REQUESTED_CHANNEL=stable bash "$root/scripts/publish-rpm.sh" incoming/rpm-stable published --test-signing
[[ -z $(ls -A releases) && -z $(git -C published status --porcelain) ]]
[[ $(git -C published rev-parse HEAD) == "$before" ]]
REQUESTED_CHANNEL=both reject "old both-channels request"
grep -q 'Public publication accepts only Stable' reject.log
REQUESTED_CHANNEL=nightly reject "old Nightly request"
grep -q 'Public publication accepts only Stable' reject.log
GITHUB_EVENT_NAME=schedule bash "$root/scripts/publish-rpm.sh" incoming/rpm-stable published
keys=published/keys
cert=$keys/RPM-GPG-KEY-321st
cp "$cert" first.asc
old=$RPM_GPG_SUBKEY_FINGERPRINT
[[ $(<"$keys/SIGNING-FINGERPRINT") == "$old" ]]
[[ $(<published/stable/source-commit) == "$GITHUB_SHA" ]]
grep -Fqx 'baseurl=https://raw.githubusercontent.com/earth4s/homepage/rpm-builds/stable/$basearch/' published/homepage-github.repo
grep -Fqx 'baseurl=https://rpm.321st.dev/homepage/stable/$basearch/' published/homepage-stable.repo
echo 2222222222222222222222222222222222222222 > incoming/rpm-stable/source-commit
reject "moved upstream tag"
grep -q 'Published upstream tag moved' reject.log
echo "$GITHUB_SHA" > incoming/rpm-stable/source-commit
publish # Verify and reuse the immutable assets.
[[ $(<published/stable/latest-release) == v1.0 ]]
[[ -d releases/v1.0 ]]
echo v1.0-9 > incoming/rpm-stable/release-tag
reject "tag and RPM release mismatch"
echo v1.0 > incoming/rpm-stable/release-tag
new_subkey
build_fixture 2
RPM_GPG_PRIVATE_KEY=$(offline --armor --export-secret-subkeys "$RPM_GPG_FINGERPRINT") PREVIOUS_SIGNER="$old" reject "multiple private subkeys"
build_fixture 1
PREVIOUS_SIGNER="$old" reject "rotation cannot replace an existing version tag"
grep -q 'higher RPM release' reject.log
build_fixture 2
reject "unapproved rotation"
grep -q 'Rotation requires a manual run with the previous signing fingerprint' reject.log
GITHUB_EVENT_NAME=schedule PREVIOUS_SIGNER="$old" reject "scheduled rotation"
grep -q 'Rotation requires a manual run with the previous signing fingerprint' reject.log
PREVIOUS_SIGNER="$old" publish
[[ $(<published/stable/latest-release) == v1.0-2 ]]
build_fixture 1
reject "same-signer RPM revision downgrade"
grep -q 'Refusing to decrease' reject.log
build_fixture 2
publish
cmp first.asc "$keys/archive/$RPM_GPG_FINGERPRINT-$(sha256sum first.asc | cut -d' ' -f1).asc"
gpg --batch --with-colons --show-keys "$cert" | grep -F "$old"
[[ $(<"$keys/SIGNING-FINGERPRINT") == "$RPM_GPG_SUBKEY_FINGERPRINT" ]]
old=$RPM_GPG_SUBKEY_FINGERPRINT
cp -a incoming/rpm-stable incoming/rpm-nightly
echo nightly > incoming/rpm-nightly/channel
echo rpm-nightly-fixture > incoming/rpm-nightly/release-tag
rm -f releases/gh-called
reject "mixed Stable and Nightly artifacts"
grep -q 'Unexpected Nightly artifact' reject.log
if bash "$root/scripts/publish-rpm.sh" incoming/rpm-nightly published --test-signing > reject.log 2>&1; then
  echo "Accepted a flat Nightly signing test"
  exit 1
fi
grep -q 'Expected a Stable artifact' reject.log
[[ ! -e releases/gh-called && -z $(git -C published status --porcelain) ]]
mv incoming/rpm-nightly saved-nightly
# Retain any metadata left by the retired channel, including its reference to
# the old release, without republishing it or blocking Stable primary rotation.
mkdir -p published/nightly
printf '%s\n' rpm-nightly-fixture > published/nightly/latest-release
git -C published add nightly
git -C published -c user.name=Example -c user.email=test@example.invalid commit -q -m 'Legacy Nightly metadata'
legacy_tree=$(git -C published rev-parse HEAD:nightly)
cp "$cert" before-primary.asc
previous_primary=$RPM_GPG_FINGERPRINT
new_primary "Second fixture"
new_subkey
build_fixture 3
reject "unapproved primary change"
grep -q 'Rotation requires a manual run with the previous signing fingerprint' reject.log
PREVIOUS_SIGNER="$old" bash "$root/scripts/publish-rpm.sh" incoming/rpm-stable published --test-signing
PREVIOUS_SIGNER="$old" publish
[[ $(<published/stable/latest-release) == v1.0-3 ]]
[[ -d releases/v1.0 && -d releases/v1.0-2 && -d releases/v1.0-3 ]]
! grep -q -- '-key-' published/stable/latest-release
[[ $(git -C published rev-parse HEAD:nightly) == "$legacy_tree" ]]
cmp before-primary.asc "$keys/archive/$previous_primary-$(sha256sum before-primary.asc | cut -d' ' -f1).asc"
[[ $(<"$keys/FINGERPRINT") == "$RPM_GPG_FINGERPRINT" ]]
[[ $(find releases -name '*.rpm' | wc -l) == 6 ]]
[[ $(git --git-dir=remote rev-parse rpm-builds) == "$(git -C published rev-parse HEAD)" ]]
if grep -r -F 'PRIVATE KEY BLOCK' published/keys; then exit 1; fi
echo "Signed and verified both architectures, release reuse, subkey and primary rotation."
