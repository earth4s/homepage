# Operating the stable release workflow

## Branches

The `rpm` branch holds only packaging and release automation. Keep it as the default branch for GitHub's scheduled and manual workflows. The `rpm-builds` branch holds public certificates, signed DNF metadata, and publication markers. Application branches are independent of release automation. The build obtains the source directly from the latest published stable release of [gethomepage/homepage](https://github.com/gethomepage/homepage/releases).

## Signing setup

Limit the [rpm-signing environment](https://github.com/earth4s/homepage/settings/environments) to the exact branch `rpm`. Create these values within that environment. Use the same variable names as KavitaRPM. GitHub environments belong to their own repositories.

| Kind | Name | Value |
| --- | --- | --- |
| Secret | `RPM_GPG_PRIVATE_KEY` | ASCII-armored export of one passphrase-protected, signing-only subkey |
| Secret | `RPM_GPG_PASSPHRASE` | That subkey's single-line passphrase |
| Variable | `RPM_GPG_FINGERPRINT` | Full primary certificate fingerprint, 40 hexadecimal digits |
| Variable | `RPM_GPG_SUBKEY_FINGERPRINT` | Full signing subkey fingerprint, 40 hexadecimal digits |

Keep the primary secret key offline. Export only the selected signing subkey using GnuPG's `--export-secret-subkeys` with an exclamation mark after the full subkey fingerprint. Keep the export and passphrase out of the repository and workflow logs.

## First release

1. Confirm [packaging validation](https://github.com/earth4s/homepage/actions/workflows/validate.yml) passes. It uses temporary test keys and a local release fixture.
2. Open [Build and publish Homepage RPMs](https://github.com/earth4s/homepage/actions/workflows/rpm.yml). Run on `rpm` with both checkboxes cleared. Inspect the `rpm-stable` artifact. This run never accesses the signing environment.
3. Select only **Test signing** to sign and verify both packages and metadata using the configured subkey. The preview runs in a temporary directory and publishes nothing.
4. When ready to make the current upstream release public, select only **Publish**. Leave the RPM release number at `1` and the previous signer blank. The workflow resolves the current stable release on each run. Check the upstream release before publishing.

A successful publication enables subsequent automatic updates. The hourly check at minute 23 UTC compares the upstream release with the catalog source marker. Only a newer stable version dispatches the build. The pipeline serializes publication, confirms the release again and pins both architecture jobs to the same upstream commit. The first RPM release uses the unmodified upstream tag. The catalog lists only the current stable build per architecture. Older GitHub releases remain available.

## Recovery and rotation

If publication stops after a GitHub release is created, rerun publication for the same version and RPM release. Existing assets must match the requested version and verify under the pinned signing key. The workflow refuses downgrades and never overwrites assets. Inspect any conflicting release before retrying.

For rotation, update the environment, enter the full current signing fingerprint from `rpm-builds/keys/SIGNING-FINGERPRINT` as the previous signer, and test signing first. When rebuilding the same upstream version, increase the RPM release number. A new upstream version starts at `1`. The public signing history stays in `keys/archive`.

## Installation checks

On an RPM host with the signed repository enabled, install with `sudo dnf install homepage`. The service starts on `127.0.0.1:3000`. Check it with the following commands.

```bash
systemctl status homepage.service
curl -fsS http://127.0.0.1:3000/api/healthcheck
journalctl -u homepage.service -n 50
```

Edit dashboard files in `/etc/homepage/` and process settings in `/etc/sysconfig/homepage`. If using a reverse proxy, set `HOMEPAGE_ALLOWED_HOSTS` to its exact hostname and optional port. Keep authentication secrets in the root-readable environment file. Restart with `sudo systemctl restart homepage`. Back up configuration before changes, and review any `.rpmnew` or `.rpmsave` files after package transactions.

Build runners check a temporary installation with the GitHub-hosted Node.js 24 runtime. Before distributing to users, test a fresh DNF install, upgrade, restart and removal under SELinux enforcing on the intended target systems. Check dashboard assets, configured widgets, data preservation and local authentication.

## Direct GitHub mirror

After the first signed publication, the [GitHub mirror](https://github.com/earth4s/homepage/tree/rpm-builds) provides a DNF repository independent of the website deployment. The mirror and website configurations use the same repository ID. Install just one of them.

```bash
curl -fsSLo homepage-stable.repo https://raw.githubusercontent.com/earth4s/homepage/rpm-builds/homepage-github.repo &&
sudo install -m 0644 homepage-stable.repo /etc/yum.repos.d/ &&
sudo dnf --refresh install homepage
```

Verify the primary fingerprint against your trusted signing key before accepting a DNF import.
