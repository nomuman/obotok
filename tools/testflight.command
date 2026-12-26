#!/bin/bash
# Use the Apple account already signed in to Xcode. Never store credentials here.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
case "${1:-}" in
  --archive-only|--upload|--upload-internal|"") ;;
  *) echo "Usage: tools/testflight.command [--archive-only|--upload|--upload-internal]" >&2; exit 2 ;;
esac
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null; then
  echo "Apple DeveloperにサインインしたMacから実行してください。" >&2
  exit 1
fi
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
if (( ${sdk%%.*} < 26 )); then
  echo "Xcodeの設定で、iOS 26以降のSDKが入ったXcodeを選んでください。" >&2
  exit 1
fi
project=(-project iOS/Obotok.xcodeproj -scheme Obotok -configuration Release -destination 'generic/platform=iOS')
settings="$(xcodebuild "${project[@]}" -showBuildSettings)"
setting() {
  awk -v k="$1" '$1 == k && $2 == "=" {print $3; exit}' <<< "$settings"
}
team="${OBOTOK_TEAM_ID:-$(setting DEVELOPMENT_TEAM)}"
if [[ -z "$team" ]]; then
  read -r -p "Obotokを配信する個人のTeam ID（英数字10文字）を入力してください  " team
fi
if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
  echo "Team IDを確認してください。" >&2
  exit 2
fi
bundle="$(setting OBOTOK_ID)"
if [[ -z "$bundle" ]]; then
  echo "Identity.xcconfigのOBOTOK_IDが未設定です。" >&2
  exit 2
fi
echo "Obotok  $bundle  /  Team $team  /  iOS SDK $sdk"
mkdir -p iOS/Build
out="$(mktemp -d "$PWD/iOS/Build/testflight.XXXXXXXX")"
archive="$out/Obotok.xcarchive"
echo "出力先  $out"
xcodebuild "${project[@]}" -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" \
  -archivePath "$archive" archive | tee "$out/build.log"
app="$archive/Products/Applications/Obotok.app"
python3 iOS/Tests/check-intents.py "$app" "$out/build.log"
check=(python3 tools/check-signing.py "$app" "$team" "$bundle" "$out/ExportOptions.plist")
if [[ "${1:-}" == --upload-internal ]]; then
  check+=(--internal-only)
fi
"${check[@]}"
if [[ "${1:-}" == --archive-only ]]; then
  echo "署名済みアーカイブを作成しました。アップロードは行っていません。"
  exit 0
fi
if [[ "${1:-}" != --upload && "${1:-}" != --upload-internal ]]; then
  echo "App Store ConnectのObotokにアップロードします。一般公開とテスターへの個別招待は行いません。"
  read -r -p "続けるには upload と入力してください  " action
  [[ "$action" == upload ]] || exit 0
fi
xcodebuild -exportArchive -allowProvisioningUpdates -archivePath "$archive" \
  -exportOptionsPlist "$out/ExportOptions.plist" -exportPath "$out/Export"
echo "Appleへのアップロードが完了しました。処理状況とテストグループをApp Store Connectで確認してください。"
open 'https://appstoreconnect.apple.com/apps' || true
