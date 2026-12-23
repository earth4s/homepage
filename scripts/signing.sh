# Sourced by publish-rpm.sh. Use one temporary GnuPG home for this run only.
prepare_signer() {
  local keys=$1 cert=$1/RPM-GPG-KEY-321st old_primary old_signer digest grip preset
  [[ $primary =~ ^[A-F0-9]{40}$ && $signer =~ ^[A-F0-9]{40}$ && $primary != "$signer" ]] ||
    die "Configure the full primary and signing subkey fingerprints"
  [[ -n $secret && -n $passphrase && $passphrase != *$'\n'* && $passphrase != *$'\r'* ]] ||
    die "A signing subkey and a single-line passphrase are required"
  mkdir -m 700 "$GNUPGHOME"
  printf '%s\n' allow-preset-passphrase 'pinentry-program /bin/false' > "$GNUPGHOME/gpg-agent.conf"
  mkdir -p "$keys/archive"
  if [[ -f $cert ]]; then
    old_primary=$(<"$keys/FINGERPRINT")
    old_signer=$old_primary  # Legacy releases recorded only the primary fingerprint.
    if [[ -f $keys/SIGNING-FINGERPRINT ]]; then old_signer=$(<"$keys/SIGNING-FINGERPRINT"); fi
    [[ $old_primary =~ ^[A-F0-9]{40}$ && $old_signer =~ ^[A-F0-9]{40}$ ]] ||
      die "Invalid published fingerprints"
    gpg --batch --with-colons --show-keys "$cert" > "$work/previous.list"
    awk -F: -v p="$old_primary" -v s="$old_signer" '
      $1=="pub" {count++}
      $1=="sec" || $1=="ssb" {bad=1}
      $1=="fpr" {if (!first) first=$10; if ($10==s) found=1}
      END {exit !(count==1 && !bad && first==p && found)}
    ' "$work/previous.list" || die "Published certificate does not match its fingerprints"
    if [[ $old_primary != "$primary" || $old_signer != "$signer" ]]; then
      [[ $GITHUB_EVENT_NAME == workflow_dispatch && ${PREVIOUS_SIGNER^^} == "$old_signer" ]] ||
        die "Rotation requires a manual run with the previous signing fingerprint"
    fi
    if [[ $old_primary == "$primary" ]]; then
      # Keep the public parts of earlier subkeys for clients checking old packages.
      gpg --batch --import "$cert"
    else
      # Stable is the only live channel. Keep legacy Nightly metadata untouched.
      [[ ! -f $repo/stable/latest-release || -d $incoming/rpm-stable ]] ||
        die "Primary rotation requires the live Stable build"
    fi
  elif [[ -e $keys/FINGERPRINT || -e $keys/SIGNING-FINGERPRINT || -e $repo/stable/latest-release || -e $repo/nightly/latest-release ]]; then
    die "Published key is missing"
  fi

  # The agent can protect a cleartext key on import. Check the export first.
  # Tag 7 is a secret subkey. Ignore the dummy primary and any stub subkeys.
  # Never log packet listings, which can contain private material.
  printf '%s\n' "$secret" | gpg --batch --no-tty --list-packets 2>/dev/null |
    awk '
      /^# off=/ {subkey=($0 ~ / tag=7 /)}
      subkey && /gnu-dummy/ {subkey=0}
      subkey && /\[v4 protected\]/ {protected_count++}
      END {exit (protected_count != 1)}
    ' || die "Expected one passphrase-protected subkey in the original export"
  printf '%s\n' "$secret" | gpg --batch --pinentry-mode loopback --passphrase-fd 3 --import 3<<<"$passphrase"
  unset secret
  grip=$(gpg --batch --with-colons --with-keygrip --list-secret-keys |
    python3 "$scripts/signing-key.py" "$primary" "$signer" "$GNUPGHOME")
  preset="$(gpgconf --list-dirs libexecdir)/gpg-preset-passphrase"
  printf '%s' "$passphrase" | "$preset" --preset "$grip"
  unset passphrase
  gpg --batch --pinentry-mode error --local-user "$signer!" --detach-sign -o "$work/probe.sig" /dev/null
  gpg --batch --armor --export "$primary" > "$work/public.asc"
  test -s "$work/public.asc"
  if [[ -f $cert ]] && ! cmp -s "$cert" "$work/public.asc"; then
    digest=$(sha256sum "$cert")
    cp "$cert" "$keys/archive/$old_primary-${digest%% *}.asc"
  fi
  cp "$work/public.asc" "$cert"
  printf '%s\n' "$primary" > "$keys/FINGERPRINT"
  printf '%s\n' "$signer" > "$keys/SIGNING-FINGERPRINT"
  mkdir "$work/rpmdb"
  # RPM 4.18 reports only a short key ID. Exclude all other subkeys from its
  # temporary trust database while keeping the full certificate for clients.
  gpg --batch --armor --export-filter "drop-subkey=fpr != $signer" --export "$primary" > "$work/verify.asc"
  rpm --dbpath "$work/rpmdb" --import "$work/verify.asc"
}

verify_package() {
  local result
  result=$(rpmkeys --dbpath "$work/rpmdb" --checksig --verbose "$1")
  # A successful digest check alone does not prove there is a signature.
  grep -Ei "Signature.*key ID ([0-9a-f]{8})?${signer: -8}: OK" <<<"$result" ||
    die "Missing signature from the configured signing subkey"
}

sign_metadata() {
  local xml=$1
  gpg --batch --pinentry-mode error --local-user "$signer!" --armor --detach-sign "$xml"
  gpg --batch --status-fd 1 --verify "$xml.asc" "$xml" |
    awk -v s="$signer" -v p="$primary" '$2=="VALIDSIG" && $3==s && $NF==p {ok=1} END {exit !ok}'
}
