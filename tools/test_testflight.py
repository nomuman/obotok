"""Offline tests for TestFlight preflight. No Apple account or network."""
import importlib.util
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('signing', root/'tools/check-signing.py')
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)


class TestArchive(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.app = Path(work.name) / 'Obotok.app'
        self.log = Path(work.name) / 'build.log'
        self.log.write_text('** ARCHIVE SUCCEEDED **')
        self.bundle = 'org.example.obotok'
        self.team = 'EXAMPLE001'
        self.share = self.app / 'PlugIns/ObotokShare.appex'
        self.lock = self.app / 'Extensions/ObotokLocked.appex'
        self.widgets = self.app / 'PlugIns/ObotokWidgets.appex'
        self.profiles = {}
        for path, suffix in [(self.app,''),(self.share,'.share'),(self.lock,'.locked'),(self.widgets,'.widgets')]:
            path.mkdir(parents=True)
            ident = self.bundle + suffix
            info = dict(CFBundleIdentifier=ident, CFBundleShortVersionString='0.1.0', CFBundleVersion='1',
                        ObotokGroup='group.' + self.bundle, ObotokShareHost='obotok.example.workers.dev')
            if path == self.app:
                info.update(CKSharingSupported=True, ObotokSigningTeam=self.team)
            (path/'Info.plist').write_bytes(plistlib.dumps(info))
            profile = {'com.apple.developer.team-identifier': self.team,
                       'application-identifier': self.team + '.' + ident}
            if path != self.lock:
                profile['com.apple.security.application-groups'] = ['group.' + self.bundle]
            if path == self.app:
                profile['com.apple.developer.icloud-services'] = ['CloudKit']
                profile['com.apple.developer.icloud-container-identifiers'] = ['iCloud.' + self.bundle]
            self.profiles[path] = profile

    def verify(self):
        signing.inspect(self.app, self.team, self.bundle, self.profiles.__getitem__)

    def test_family_export(self):
        self.verify()
        options = signing.options(self.team)
        self.assertEqual(options['iCloudContainerEnvironment'], 'Production')
        self.assertEqual(options['destination'], 'upload')
        self.assertFalse(options['testFlightInternalTestingOnly'])
        self.assertTrue(options['manageAppVersionAndBuildNumber'])

    def test_internal_export_keeps_the_checked_build_number(self):
        options = signing.options(self.team, internal_only=True)
        self.assertEqual(options['iCloudContainerEnvironment'], 'Production')
        self.assertEqual(options['destination'], 'upload')
        self.assertTrue(options['testFlightInternalTestingOnly'])
        self.assertFalse(options['manageAppVersionAndBuildNumber'])

    def test_unrelated_signing_team(self):
        self.profiles[self.widgets]['com.apple.developer.team-identifier'] = 'EXAMPLE002'
        with self.assertRaises(SystemExit): self.verify()

    def test_private_camera_with_shared_entitlement(self):
        self.profiles[self.lock]['com.apple.security.application-groups'] = ['unwanted']
        with self.assertRaises(SystemExit): self.verify()

    def test_unexpected_family_container(self):
        self.profiles[self.app]['com.apple.developer.icloud-container-identifiers'] = ['iCloud.wrong']
        with self.assertRaises(SystemExit): self.verify()

    def test_missing_backend(self):
        path = self.app / 'Info.plist'
        info = plistlib.loads(path.read_bytes())
        info.pop('ObotokShareHost')
        path.write_bytes(plistlib.dumps(info))
        with self.assertRaises(SystemExit): self.verify()

    def test_store_configuration_not_embedded(self):
        (self.app / 'Plus.storekit').touch()
        with self.assertRaises(SystemExit): self.verify()

    def test_mismatched_group(self):
        self.profiles[self.share]['com.apple.security.application-groups'] = ['group.org.example.other']
        with self.assertRaises(SystemExit): self.verify()


if __name__ == '__main__':
    unittest.main()
