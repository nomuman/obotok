#!/bin/bash
# Use only a newly-created disposable test phone with the repository fixture.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="${1:?Pass the path to a simulator build of Obotok.app}"
output="${2:?Pass an empty screenshot output directory}"
mkdir -p "$output"
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import sys,json
rows=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["identifier"].split(".")[-1].startswith("iOS-") and int(r["version"].split(".")[0])>=18]
assert rows, "Install an iOS 18+ Simulator runtime"
print(min(rows,key=lambda r: tuple(map(int,r["version"].split("."))))["identifier"])')
phone=$(xcrun simctl create ObotokCheck com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
trap 'xcrun simctl shutdown "$phone" || true; xcrun simctl delete "$phone"' EXIT
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b
xcrun simctl install "$phone" "$app"
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
data=$(xcrun simctl get_app_container "$phone" "$bundle" data)
id="CC707670-1859-43CC-AB82-2D414DD871B5"
record="$data/Library/Application Support/Obotok/$id"
mkdir -p "$record"
# Simulate suspension between committing a page and writing its manifest.
cp webptest/fixtures/school.jpg "$record/4472FE91-EA47-4F28-9D68-200DCAEB5B55.jpg"
xcrun simctl launch "$phone" "$bundle" -AppleLanguages '(ja)' -AppleLocale ja_JP
python3 - "$record/record.json" <<'PY'
import sys,time,pathlib,json
p=pathlib.Path(sys.argv[1])
for _ in range(85):
    if p.exists():
        record=json.loads(p.read_text())
        assert len(record["pages"])==1
        page=record["pages"][0]
        if not page["pending"]:
            print("Recovered one page. OCR text length:",len(page["text"]),"vision failed:",page["failed"])
            assert not page["failed"] and len(page["text"]) > 25, "Fixture text missing"
            break
    time.sleep(1)
else:
    raise RuntimeError("Recovery or Vision did not finish")
PY
for view in archive "record/$id" search due family capture; do
    SIMCTL_CHILD_OBOTOK_TEST_ENTRY="$view" xcrun simctl launch --terminate-running-process "$phone" "$bundle" -AppleLanguages '(ja)' -AppleLocale ja_JP
    sleep 4
    xcrun simctl io "$phone" screenshot "$output/${view%%/*}.png"
done
# Ignore the status bar when checking for a prompt masking multiple screens.
python3 - "$output" <<'PY'
import hashlib, pathlib, subprocess, sys, tempfile
images = {}
with tempfile.TemporaryDirectory() as temp:
    for view in ("archive", "record", "search", "due", "family", "capture"):
        src = pathlib.Path(sys.argv[1]) / (view + ".png")
        cropped = pathlib.Path(temp) / "view.bmp"
        subprocess.run(["sips","-c","2250","1100","-s","format","bmp",str(src),"--out",str(cropped)],check=True,stdout=subprocess.DEVNULL)
        key = hashlib.sha256(cropped.read_bytes()).digest()
        assert key not in images, f"{view} and {images[key]} were identical"
        images[key] = view
    print("Six distinct screens captured")
PY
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
