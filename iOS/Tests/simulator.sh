#!/bin/bash
# Use only a newly-created disposable test phone with the repository fixture.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="${1:?Pass the path to a simulator build of Obotok.app}"
output="${2:?Pass an empty screenshot output directory}"
xcrun --sdk macosx swift iOS/Tests/check-sounds.swift "$app"
mkdir -p "$output"
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import sys,json
rows=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["identifier"].split(".")[-1].startswith("iOS-") and int(r["version"].split(".")[0])>=18]
assert rows, "Install an iOS 18+ Simulator runtime"
print(min(rows,key=lambda r: tuple(map(int,r["version"].split("."))))["identifier"])')
phone=$(xcrun simctl create ObotokCheck com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
trap 'xcrun simctl shutdown "$phone" || true; xcrun simctl delete "$phone"' EXIT
echo "Booting $runtime"
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b
echo "Installing Obotok"
xcrun simctl install "$phone" "$app"
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
python3 iOS/Tests/screens.py "$phone" "$bundle" "" "$output"
xcrun simctl terminate "$phone" "$bundle"
echo "Preparing interrupted save"
data=$(xcrun simctl get_app_container "$phone" "$bundle" data)
id="CC707670-1859-43CC-AB82-2D414DD871B5"
record="$data/Library/Application Support/Obotok/$id"
mkdir -p "$record"
# Simulate suspension between committing a page and writing its manifest.
cp webptest/fixtures/school.jpg "$record/4472FE91-EA47-4F28-9D68-200DCAEB5B55.jpg"
echo "Launching Obotok for recovery"
xcrun simctl launch "$phone" "$bundle" -AppleLanguages '(ja)' -AppleLocale ja_JP
python3 - "$record/record.json" <<'PY'
import sys,time,pathlib,json
p=pathlib.Path(sys.argv[1])
deadline = time.monotonic() + 300
recovered = False
while time.monotonic() < deadline:
    if p.exists():
        record=json.loads(p.read_text())
        assert len(record["pages"])==1
        if not recovered:
            print("Recovered the manifest. Waiting for Vision.", flush=True)
            recovered = True
        page=record["pages"][0]
        if not page["pending"]:
            print("Recovered one page. OCR text length:",len(page["text"]),"vision failed:",page["failed"])
            assert not page["failed"] and len(page["text"]) > 25, "Fixture text missing"
            break
    time.sleep(1)
else:
    raise RuntimeError("Vision did not finish" if recovered else "Record was not recovered")
PY
python3 iOS/Tests/screens.py "$phone" "$bundle" "$id" "$output"
xcrun simctl terminate "$phone" "$bundle"
xcrun simctl launch "$phone" "$bundle"
sleep 2
python3 - "$record/record.json" <<'PY'
import sys,json,pathlib
p=pathlib.Path(sys.argv[1])
record=json.loads(p.read_text())
assert len(record["pages"])==1 and not record["pages"][0]["pending"]
assert len(list(p.parent.parent.glob("*/record.json")))==1
print("Recovered record persisted across relaunch without duplication")
PY
if [[ "${OBOTOK_CHECK_REMINDER:-0}" == 1 ]]; then
    ruby iOS/Tests/reminders.rb "$phone" "$bundle" "$record"
fi
