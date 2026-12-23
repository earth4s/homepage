"""Keep Stable releases monotonic and require a new RPM revision for key changes."""
import re
import sys


def parse_tag(tag):
    match = re.fullmatch(r"v([0-9]+(?:\.[0-9]+){1,3})(?:-([1-9][0-9]*))?", tag)
    if not match:
        match = re.fullmatch(
            r"rpm-stable-v([0-9]+(?:\.[0-9]+){1,3})(?:-([1-9][0-9]*))?-key-[A-F0-9]{40}", tag)
    if not match:
        raise ValueError("Invalid published or requested release tag")
    version = match[1]
    numeric = tuple(int(part) for part in version.split('.'))
    return version, numeric + (0,) * (4 - len(numeric)), int(match[2] or '1')


def check(old_tag, old_source, new_tag, new_source, old_primary, old_signer, primary, signer):
    old_version, old_numeric, old_release = parse_tag(old_tag)
    version, numeric, release = parse_tag(new_tag)
    for source, value in ((old_source, old_version), (new_source, version)):
        if source != 'https://github.com/gethomepage/homepage/tree/v' + value:
            raise ValueError("Release tag and upstream source disagree")
    if numeric < old_numeric or (numeric == old_numeric and release < old_release):
        raise ValueError("Refusing to decrease the published Stable version or RPM release")
    if numeric == old_numeric and (old_primary, old_signer) != (primary, signer) and release <= old_release:
        raise ValueError("Signer rotation for the same upstream version requires a higher RPM release")


if __name__ == '__main__':
    try:
        check(*sys.argv[1:])
    except (ValueError, TypeError) as error:
        sys.exit('Publication stopped. ' + str(error))
