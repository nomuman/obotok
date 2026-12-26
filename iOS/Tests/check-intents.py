"""Check the artifacts that Xcode actually feeds to Siri, including dependencies."""
from pathlib import Path
import re
import sys

app, build_log = map(Path, sys.argv[1:])

def check(bundle, intents):
    root = bundle / 'Metadata.appintents'
    source = root / 'extract.actionsdata'
    if not source.is_file() or source.stat().st_size == 0:
        raise SystemExit(f'No App Intents metadata for {bundle.name}')
    contents = source.read_bytes()
    print(bundle.name, 'App Intents metadata:', len(contents), 'bytes', sorted(f.name for f in root.iterdir()))
    for name in intents:
        if name.encode() not in contents:
            raise SystemExit(f'{bundle.name} missing {name}')
    return root

log = build_log.read_text(errors='replace')
errors = [line for line in log.splitlines()
          if 'Unable to parse extract.actionsdata' in line or
          re.search(r'appintents\w+\[.*?\].*?error:', line, re.I)]
if errors:
    raise SystemExit('\n'.join(errors))
capture = ['ObotokCaptureIntent']
metadata = check(app, capture + ['ObotokSearchIntent', 'ObotokDueIntent', 'ObotokFamilyIntent'])
check(app / 'PlugIns/ObotokWidgets.appex', capture)
check(app / 'Extensions/ObotokLocked.appex', capture)
# No custom action belongs in the share sheet, but the parent consumes its metadata.
check(app / 'PlugIns/ObotokShare.appex', [])
print('Verified camera, search, deadlines and family intents.')
