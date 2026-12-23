"""Resolve the newest published stable release and compare it to the signed catalog."""
import json
from pathlib import Path
import re
import subprocess
import sys

UPSTREAM = "gethomepage/homepage"
PREFIX = f"https://github.com/{UPSTREAM}/tree/"
TAG = r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{UPSTREAM}/{path}"]))


def version(tag):
    match = re.fullmatch(TAG, tag)
    if not match:
        raise ValueError(f"Invalid stable tag {tag!r}")
    return tuple(map(int, match.groups()))


def catalog(root):
    folder = root / "stable"
    if not folder.exists():
        if any((root / name).exists() for name in ("keys", "homepage-stable.repo")):
            raise ValueError("Missing published stable catalog")
        return None
    tag = (folder / "source-url").read_text().strip().removeprefix(PREFIX)
    if (folder / "source-url").read_text().strip() != PREFIX + tag:
        raise ValueError("Invalid upstream source")
    release = (folder / "latest-release").read_text().strip()
    if not re.fullmatch(re.escape(tag) + r"(?:-[1-9][0-9]*)?", release):
        raise ValueError("Published tag disagrees with source")
    return version(tag)


def resolve(root, mode, requested=""):
    current = catalog(root)
    if current is None and mode != "manual":
        print("First publication requires a manual run.", file=sys.stderr)
        return
    latest = api("releases/latest")
    if latest["draft"] is not False or latest["prerelease"] is not False or not latest["published_at"]:
        raise ValueError("Expected a published stable release")
    tag = latest["tag_name"]
    target = version(tag)
    if mode != "manual" and (target <= current or (mode == "dispatch" and requested != tag)):
        print("No new matching stable release.", file=sys.stderr)
        return
    if mode == "manual" and current and target < current:
        raise ValueError("Refusing a downgrade")
    sha = api("commits/" + tag)["sha"]
    if not re.fullmatch("[a-f0-9]{40}", sha):
        raise ValueError("Invalid upstream commit")
    print(f"tag={tag}")
    print(f"sha={sha}")


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode not in ("manual", "dispatch", "check"):
        sys.exit("Unknown release mode")
    resolve(Path("published"), mode, *sys.argv[2:])
