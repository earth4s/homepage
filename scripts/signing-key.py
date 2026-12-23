"""Validate GnuPG's machine-readable secret key listing and print the usable keygrip."""
import sys
from pathlib import Path

primary, signer, home = sys.argv[1:]
keys = []
for line in sys.stdin:
    fields = line.rstrip("\n").split(":")
    if fields[0] in ("sec", "ssb"):
        key = dict(kind=fields[0], validity=fields[1], usage=fields[11], token=fields[14])
        keys.append(key)
    elif fields[0] in ("fpr", "grp"):
        keys[-1][fields[0]] = fields[9]

roots = [k for k in keys if k["kind"] == "sec"]
if len(roots) != 1 or roots[0]["fpr"] != primary or roots[0]["token"] != "#":
    sys.exit("Expected one pinned primary with NO primary secret material")
available = [k for k in keys if k["token"] != "#"]
if len(available) != 1 or available[0]["fpr"] != signer or available[0]["token"] != "+":
    sys.exit("Export only the pinned signing subkey with --export-secret-subkeys 'FINGERPRINT!'")
sub = available[0]
for key in (roots[0], sub):
    if key["validity"] in ("r", "e", "d", "i") or "D" in key["usage"]:
        sys.exit("Signing certificate is revoked, expired, disabled or invalid")
if sub["kind"] != "ssb" or sub["usage"] != "s":
    sys.exit("A signing-only subkey is required")
grip = sub["grp"]
secret = Path(home, "private-keys-v1.d", grip + ".key")
if b"(protected-private-key" not in secret.read_bytes():
    sys.exit("The signing subkey must be passphrase protected")
print(grip)
