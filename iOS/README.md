# Obotok for iPhone

Obotokで撮った書類やラベルは、写真に写った言葉や型番で探せます。文字の読み取りと検索はiPhone内で行います。

- **iPhoneで使う**　iOS 18以降とTestFlightの招待があれば、Macなしで[インストール](../docs/testflight.md#iphoneで最初の1枚を試す)・[更新](../docs/testflight.md#testflightから更新する)できます。
- **Macで開発する**　[Xcodeで試す](#xcodeで試す) ・ [実機で動かす](#署名して実機で動かす) ・ [テストを実行する](#開発と検証)

## 撮影と取り込み

シャッターか音量ボタンで撮影します。「保存しました」と出たら、文字の読み取りを待たずにアプリを閉じてかまいません。途中で止まっても、次に開くと読み取りを再開します。

- 表と裏をまとめるには、表を撮った直後に「裏面を撮る」か「ページ追加」を押します。あとから記録を開いて追加することもできます。
- 何枚も続けて撮るときは、対応機種で「…」→「書類をスキャン」を選べます。
- 手元の写真は「写真を取り込む」か、ほかのアプリの共有シートから一度に10枚まで取り込めます。共有シートでは1枚40 MiBまでです。元の写真は残ります。

## 撮ったものを探す

たとえば、説明書の2ページ目にだけ「FN-5028K」と書いてあれば、「探す」に「5028」と入力してそのページを直接開けます。日付や自分で付けた呼び名でも探せます。

一致した箇所には黄色い線が付きます。位置が分からないときは読み取った行を表示します。写真をタップすると、線のない元の画像を拡大できます。

よく見る写真は「撮ったもの」で長押ししてピン留めできます。日付の横のボタンで種類や完了状態を絞り込めます。絞り込みを解除しても検索語は残ります。

<details>
<summary>ロック画面、ウィジェット、Siriから開く</summary>

- ロック画面やコントロールセンターには「Obotok で撮る」を追加できます。対応機種ではアクションボタンにも割り当てられます。
- 中サイズのウィジェット「撮る・探す」か、アプリアイコンの長押しで、撮影・検索・期限・家族を選べます。「今週の期限」はアプリを一度開くと7日分の件数を表示します。
- Siriには「オボトックで探す」などと話しかけます。ショートカットは「撮る」「探す」「期限を確認」「家族の共有」の4つです。

ロック中は過去の写真や家族の情報を表示しません。ロック画面や共有シートから保存した写真は、Obotokを開いて取り込むと検索や通知の対象になります。

</details>

## 期限と通知

「期限」には、書類の締め切りと通知の日時が別々に表示されます。「写真で確認」にある記録は、日付の横のボタンで元のページを拡大して確かめてください。

| 表示 | 意味と操作 |
|---|---|
| 未予約 | 候補の日時でよければ「この日時に通知する」を押します。 |
| 予約済み・通知を予約済み | iPhoneに予約があります。記録を完了にすると通知は止まります。 |
| 予約未確認 | 記録を開きます。予約に失敗したときは「同じ日時でもう一度予約」を、通知がオフのときは設定へのリンクを押します。 |

候補がなければ「日時を選んで通知」で指定します。日時を変えるときに「次の『…』にも使う」を選ぶと、準備の種類ごとに何日前の何時に知らせるかを覚えます。容器を乾かす日を早めても、保冷剤を凍らせる日は変わりません。

### 自動で予約する

「…」→「設定」→「期限の前に知らせる」をオンにします。初期設定はオフです。

オンにした後に撮った写真から、年を含む期限を1つだけ読み取れたときなどに通知を予約します。日付が複数ある書類、裏面の確認が必要な書類、食品の消費期限は[自動通知の対象外](Core/Logic/Record.swift)です。

同時に予約できるのは最大60件です。通知の本文に書類の文字や呼び名は表示しません。

## 家族に渡す

送るページを開いて写真を確認してください。共有するのは選んだ1枚です。位置情報や読み取り結果は送りませんが、**写真に写った名前や住所は相手にも見えます。**

- 「家族を招待する」と表示される場合は、iCloudで相手を招待します。写真の共有画面でアルバムを選び「送る」を押します。あとから参加した人も過去の共有分を見られます。
- [共有コードを使う場合](../docs/support.md#家族に写真を渡す)は、受け取る人が「家族」でコードを貼り付けます。発行から24時間はコードを知る人なら誰でも写真を受け取れます。途中で取り消すことはできません。

自分の記録を削除しても、共有した写真や相手が保存したコピーは消えません。

## 保管と復元

**アプリを削除すると、端末内の記録も消えます。** Obotokで撮った写真は「写真」アプリにもiPhoneのバックアップにも入りません。大切な記録は1件ずつ書き出してください。

1. 記録を開き「暗号化して書き出す」を押します。
2. 復元キーをファイルとは別の場所に保管し、「キーを別の場所に保管した」をオンにします。キーは毎回変わり、再発行できません。
3. 「ファイルに保存」を押し、「保存したファイルを選んで確認」で写真を開けるか確かめます。

復元するときは「設定」→「暗号化ファイルを開く」でファイルを選び、復元キーを入力します。「中身を確認」で写真を見てから、新しい記録に保存します。

上限は1件40ページ、合計40 MB、1枚16 MBです。Obotokは写真を元の順番で復元し、文字を読み取り直します。通知、呼び名、共有権限は戻りません。

## Xcodeで試す

Xcode 26.6を想定しています。Xcode 16.4ではSiri用のメタデータを生成できません。アプリのビルドに外部パッケージやAPIキーは不要です。

以下のコマンドはすべてリポジトリのルートで実行します。

1. `open iOS/Obotok.xcodeproj` でプロジェクトを開きます。
2. スキームに `Obotok`、実行先にiOS 18以降のiPhoneシミュレータを選び、実行します。
3. シミュレータでは撮影の代わりに、次のコマンドで[見本のおたより](../webptest/fixtures/school.jpg)を写真ライブラリに追加します。

```sh
xcrun simctl addmedia booted webptest/fixtures/school.jpg
```

Obotokの「写真を取り込む」で見本を選びます。アプリを起動し直し、「探す」で「行事」と検索して同じ写真を開ければ成功です。検索画面は `xcrun simctl openurl booted obotok://search` でも開けます。

## 署名して実機で動かす

[既定のBundle ID](Support/Identity.xcconfig) は `jp.nomuman.obotok` です。自分のチームで署名するには、Git管理外の `iOS/Support/Local.xcconfig` に次の2行を書き、値を置き換えます。

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
OBOTOK_ID = com.example.obotok
```

Xcodeの「Signing & Capabilities」で各ターゲットのチームと署名を確認します。表の `ID` は `OBOTOK_ID` の値です。

| ターゲット | Bundle ID | 設定 |
|---|---|---|
| Obotok | `ID` | App Group `group.ID`、CloudKitコンテナ `iCloud.ID` |
| ObotokWidgets | `ID.widgets` | 同じApp Group |
| ObotokShare | `ID.share` | 同じApp Group |
| ObotokLocked | `ID.locked` | ロック中の撮影専用 |

iCloud共有はシミュレータでは使えません。異なるiCloudアカウントの実機2台で試します。配布前に[CloudKitの設定](../docs/testflight.md#初回に必要な設定)を確認してください。

## 開発と検証

最初のコマンドで検索や期限の判定をテストします。次のコマンドで[暗号化した写真の復元](Backup/SealedBackup.swift)と、[共有画像](Family/FamilyImages.swift)に位置情報が残らないことを確認します。

```sh
swift test --package-path iOS
bash iOS/Tests/apple.sh
```

シミュレータでは、保存を中断した写真が再起動後に1件だけ残ることを確認します。テスト専用の端末を作成して終了時に削除し、スクリーンショットを `iOS/Build/screens` に残します。

```sh
xcodebuild -project iOS/Obotok.xcodeproj -scheme Obotok -configuration Debug \
  -derivedDataPath iOS/Build -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

bash iOS/Tests/simulator.sh \
  iOS/Build/Build/Products/Debug-iphonesimulator/Obotok.app iOS/Build/screens
```

### 通知から元の記録を開くテスト

上の `bash` コマンドを次に置き換えると、75秒後に届くよう通知を予約し、タップして対象の記録が開くかをテストします。既定のBundle IDとRubyの `xcodeproj` が必要です。

```sh
OBOTOK_CHECK_REMINDER=1 bash iOS/Tests/simulator.sh \
  iOS/Build/Build/Products/Debug-iphonesimulator/Obotok.app iOS/Build/reminder-screens
```

[実機での確認手順](../docs/ios-acceptance.md) ・ [画面ごとの利用例](../docs/ios-personas.md) ・ [GitHub Actions](https://github.com/nomuman/obotok/actions/workflows/ios.yml) ・ [LINE Seed JPのライセンス](Resources/LINE-Seed-JP-OFL.txt)
