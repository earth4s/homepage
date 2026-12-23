import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('policy', Path(__file__).resolve().parents[1] / 'scripts/release-policy.py')
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class ReleasePolicyTests(unittest.TestCase):
    def check(self, old, new, rotate=False):
        old_version = policy.parse_tag(old)[0]
        new_version = policy.parse_tag(new)[0]
        policy.check(old, 'https://github.com/gethomepage/homepage/tree/v' + old_version,
                     new, 'https://github.com/gethomepage/homepage/tree/v' + new_version,
                     'primary', 'old', 'primary', 'new' if rotate else 'old')

    def test_same_release_reuse_and_upgrades(self):
        for old, new in [('v0.9.2', 'v0.9.2'), ('v0.9.2-2', 'v0.9.2-2'),
                         ('v0.9.2', 'v0.9.2-2'), ('v0.9.2-2', 'v0.9.3')]:
            with self.subTest(old=old, new=new):
                self.check(old, new)

    def test_downgrades_are_rejected(self):
        for old, new in [('v0.9.2-2', 'v0.9.2'), ('v0.9.2', 'v0.9.1-9')]:
            with self.subTest(old=old, new=new), self.assertRaisesRegex(ValueError, 'decrease'):
                self.check(old, new)

    def test_rotation_requires_higher_revision_including_legacy_tags(self):
        for old in ['v0.9.2', 'rpm-stable-v0.9.2-key-' + 'A' * 40]:
            with self.subTest(old=old):
                with self.assertRaisesRegex(ValueError, 'higher RPM release'):
                    self.check(old, 'v0.9.2', rotate=True)
                self.check(old, 'v0.9.2-2', rotate=True)

    def test_source_mismatch_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'upstream source'):
            policy.check('v0.9.2', 'https://example.invalid/', 'v0.9.2',
                         'https://github.com/gethomepage/homepage/tree/v0.9.2', 'p', 's', 'p', 's')


unittest.main()
