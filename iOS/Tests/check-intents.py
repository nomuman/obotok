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
# The share sheet accepts image attachments only, so it has no Siri actions.
if not (app / 'PlugIns/ObotokShare.appex/Info.plist').is_file():
    raise SystemExit('Missing share extension')
if not any(p.is_file() and p.stat().st_size for p in (metadata / 'nlu').rglob('*')):
    raise SystemExit('Missing Siri language model')
phrases = ['で撮る', 'のカメラを開く', 'で探す', 'で期限を確認', 'で共有を開く', 'で家族の共有を開く']
# Xcode can reuse a cached training result on an incremental build.
if 'Starting AppIntents SSU YAML Generation' in log and 'Training ' in log:
    ja = [line for line in log.splitlines() if 'Training ' in line and 'for ja' in line]
    if not all(any(phrase in line for line in ja) for phrase in phrases):
        raise SystemExit('Incomplete Japanese Siri training')
    print('Verified all six Japanese Siri phrases.')
print('Verified camera, search, deadlines and family intents.')
