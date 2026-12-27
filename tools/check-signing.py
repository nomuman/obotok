"""Verify the local archive's identity and produce Xcode's TestFlight upload options."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def signed_entitlements(bundle):
    subprocess.run(['codesign', '--verify', '--strict', str(bundle)], check=True)
    data = subprocess.check_output(['codesign', '-d', '--xml', '--entitlements', '-', str(bundle)])
    return plistlib.loads(data)


def inspect(app, team, bundle, entitlements=signed_entitlements):
    parts = {'': app, '.share': app / 'PlugIns/ObotokShare.appex',
             '.widgets': app / 'PlugIns/ObotokWidgets.appex',
             '.locked': app / 'Extensions/ObotokLocked.appex'}
    version = None
    for suffix, part in parts.items():
        ident = bundle + suffix
        info = plistlib.loads((part / 'Info.plist').read_bytes())
        require(info.get('CFBundleIdentifier') == ident, f'Unexpected bundle ID for {ident}')
        pair = info['CFBundleShortVersionString'], info['CFBundleVersion']
        version = version or pair
        require(pair == version, f'Version mismatch for {ident}')
        profile = entitlements(part)
        require(profile.get('com.apple.developer.team-identifier') == team, f'Wrong team for {ident}')
        require(profile.get('application-identifier', '').partition('.')[2] == ident,
                f'Wrong signed application identifier for {ident}')
        groups = profile.get('com.apple.security.application-groups', [])
        if suffix == '.locked':
            require(not groups, 'Locked camera must not access shared records')
        else:
            require('group.' + bundle in groups and info.get('ObotokGroup') == 'group.' + bundle,
                    f'App Group missing from {ident}')
        if not suffix:
            require(re.fullmatch(r'obotok\.[a-z0-9-]+\.workers\.dev', info.get('ObotokShareHost', '')),
                    'Set OBOTOK_SHARE_HOST to the deployed Obotok Worker before distribution')
            require(not list(part.rglob('*.storekit')) and not list(part.rglob('*.xctest')),
                    'Test resources found in the application')
            require(info.get('CKSharingSupported') and info.get('ObotokSigningTeam') == team,
                    'Family invitation handling is unavailable')
            require('CloudKit' in profile.get('com.apple.developer.icloud-services', [])
                    and 'iCloud.' + bundle in profile.get('com.apple.developer.icloud-container-identifiers', []),
                    'CloudKit container missing')
    print('Verified signed application and three extensions:', bundle, *version)


def options(team, internal_only=False):
    return dict(method='app-store-connect', destination='upload', signingStyle='automatic',
                teamID=team, iCloudContainerEnvironment='Production',
                manageAppVersionAndBuildNumber=not internal_only, uploadSymbols=True,
                testFlightInternalTestingOnly=internal_only)


if __name__ == '__main__':
    application, team_id, bundle_id, destination, *flags = sys.argv[1:]
    require(flags in ([], ['--internal-only']), 'Unexpected export option')
    inspect(Path(application), team_id, bundle_id)
    Path(destination).write_bytes(plistlib.dumps(options(team_id, internal_only=bool(flags))))
