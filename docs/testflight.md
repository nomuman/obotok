# Obotokを家族で試す

本人だけで使う場合はTestFlightの内部テストで完結します。家族にも配布するときはメールで招待する外部テストを使います。テストアプリの招待と、写真を共有するiCloudの招待は別々です。

## TestFlightから更新する

iPhoneでTestFlightを開き、Obotokの「アップデート」を押します。**アプリを削除すると端末内の記録も消えます。** 更新後のバージョンとビルド番号はObotokの「…」→「設定」で確認できます。

- 書類がある状態でアプリを終了し、アイコンから起動します。「撮ったもの」が開いたら画面下の「撮る」を押し、カメラ左下の「一覧」で戻ります。
- 保存済みの記録を開き、「ページを追加」→「…」→「写真をページとして追加」で裏面の写真を選びます。最後に追加したページが開きます。
- 一覧の検索欄から裏面だけにある言葉や日付を探します。たとえば「2027年1月8日」を読み取れたら「2027/1/8」や「1/8」でも探せます。
- 文字の読み取りは端末内で行います。表の別々の欄にある見出しと日付を組み合わせた候補では、自動で通知を予約しません。重要な日付は写真と見比べ、必要なら「日時を選んで通知」で指定してください。

## iPhoneで最初の1枚を試す

1. iOS 18以降のiPhoneに[AppleのTestFlight](https://apps.apple.com/jp/app/testflight/id899247664)を入れます。
2. 同じiPhoneで招待メールを開き、TestFlightで招待を承諾してObotokをインストールします。すでに承諾している場合はTestFlightの一覧からObotokを開きます。
3. カメラを許可し、架空の予定を書いた紙を1枚撮ります。保存の合図を確認したらアプリを終了し、アイコンから起動します。「撮ったもの」の検索欄で紙に書いた言葉を探します。認識に時間がかかる場合は少し待ってください。
4. 一人で試す場合はここまでです。家族を招待するまで写真を共有する操作は必要ありません。アプリを削除すると手元の記録も消えるため、原本は残してください。

## 再開時に確認すること

- まず配布先チームと本体のBundle IDを照合し、App Store Connectの「TestFlight」でビルドとアップロード履歴の両方を確認します。アップロードが進行中、またはAppleで処理中の場合は再送せず、同じバージョンとビルド番号の処理結果を待ちます。
- 有効なビルドがあれば、そのビルドの輸出コンプライアンスと内部グループへの割り当て、本人の招待状態を確認します。メールが届かないときはテスターの招待を再送します。本人の内部テストだけなら外部審査への提出は不要です。
- 署名プロファイルのApp GroupsやiCloud Containersが空の場合は、Apple DeveloperのIdentifiersでグループとコンテナを作成し、各App IDの「Configure」で割り当てて保存します。機能のチェックだけでは関連付けは完了しません。再度アーカイブして署名を検査します。

## 初回に必要な設定

1. Xcode 26.6の「Settings → Accounts」で、配布に使うApple Developer Programのアカウントにサインインします。[メンバーシップの詳細](https://developer.apple.com/account/)から配布先チームのTeam IDを確認します。
2. [識別子](https://developer.apple.com/account/resources/identifiers/list)で、[本体と拡張の4つのID](../iOS/README.md#署名して実機で動かす)と機能を確認します。既定の本体IDは `jp.nomuman.obotok`、拡張の末尾は `.share`、`.widgets`、`.locked`。本体・共有・ウィジェットに `group.jp.nomuman.obotok`、本体にCloudKitの `iCloud.jp.nomuman.obotok` を関連付けます。ほかのIDを使う場合は、各IDとローカル設定を同じベースに合わせます。
3. [App Store Connectのアプリ](https://appstoreconnect.apple.com/apps)で同じバンドルIDのレコードを確認します。未作成なら「＋ → 新規アプリ」でiOS、Obotok、日本語、本体のバンドルIDを選択します。SKUの例は `obotok-ios-001`。重複するレコードは作りません。
4. [CloudKit Console](https://icloud.developer.apple.com/)で自分のObotokコンテナを開きます。開発側の `FamilyPhoto` に `photo`（Asset）と `thumbnail`（Bytes）を用意します。実機で開発版を使って架空の写真を送る方法でも作成できます。家族共有はプライベートと共有データベースを使います。公開データベースの `FamilyPhoto` に対する読み取り・作成・書き込み権限を外し、家族テストの前に変更差分を確認して、スキーマをProductionに反映します。実際の個人写真をサンプルに使う必要はありません。

## Macからアップロード

リポジトリのルートで実行します。初回は上記の設定が必要です。本人の内部テスト専用にする場合は、配布済み・処理中のものと重ならないビルド番号をプロジェクトで指定してから実行します。

```sh
bash tools/testflight.command --upload-internal
```

[スクリプト](../tools/testflight.command)はXcodeのログイン状態を利用します。Team IDは `iOS/Support/Local.xcconfig` の `DEVELOPMENT_TEAM` か、環境変数 `OBOTOK_TEAM_ID` から読み、未設定なら入力を求めます。秘密鍵、パスワード、確認コードは入力しません。ローカルの設定、署名ファイル、ビルドログはGitに追加しません。

- `--archive-only` なら署名とアーカイブの検査までです。引数なしで起動した場合はアップロード直前に確認します。
- 実行時は本体と3拡張の署名、ID、バージョン、App Group、CloudKit、Siriの4操作を調べます。エラーがあれば送信を停止します。
- `--upload-internal` は指定したビルド番号を維持し、外部テストと一般公開に使えない設定で送信します。家族にも配布する場合は別ビルドを `--upload` で送信します。この場合はXcodeがビルド番号を管理します。
- 出力は `iOS/Build/testflight.*/` に残ります。GitHubの検査環境は署名や送信を行いません。CIが成功してもTestFlightでの処理は始まりません。

## 配信する

1. App Store Connectの「Obotok → TestFlight」で処理が終わったビルドを選びます。暗号化について質問された場合は、OSのCryptoKitによるAES-GCMを記録の書き出しと復元に使っていることを踏まえ、実際の配布条件に合わせて回答します。
2. 内部グループのメンバーが本人だけであることを確認してビルドを割り当てます。起動・撮影・検索を試します。**本人用はここで完了です。**
3. 家族への配布を開始するときは、外部グループ「家族」に外部配布可能なビルドを追加します。下のテスト情報と、実際に連絡可能なフィードバック先・審査連絡先を入力し、初回のTestFlight審査に提出します。公開リンクは作りません。
4. 承認後、家族のメールアドレスを指定して招待します。自動通知を選ばなかった場合はテスターに通知します。各自のiPhoneでTestFlightからインストールします。
5. 一覧の「…」→「家族」か、カメラ右上の人のアイコンから「家族を招待する」を選びます。相手が参加したら、確認用の紙の写真を1枚送ります。相手側でアルバムを更新し、自分用の記録が共有されていないことを確かめます。

## テスト情報の文案

### ベータ版の説明

Obotokは、お知らせ、持ち物、食品のラベルを撮って後で探せるiPhone用のカメラです。写真アプリとは別に端末内に保存します。文字の読み取りと検索は端末内で行います。自分で選んだ写真はiCloudの招待制アルバムで共有できます。

### テストしてほしいこと

- 手書きのメモやお知らせを1枚撮り、閉じてから元の言葉で検索してください。小さい字が読めない場合は、どんな紙だったかをお知らせください。
- 紙の表と裏を追加し、共有する前に相手に渡すページが合っているか確認してください。
- 「オボトックで撮る」「オボトックで探す」とSiriに話しかけてください。設定で通知を有効にした場合は、提案された日時と紙に書かれた期限を見比べてください。
- テスト中は原本を残してください。アプリを削除すると手元の記録も消えます。実際の個人情報が写ったスクリーンショットは送らないでください。

### 審査メモ

撮影・検索にはアプリ独自のアカウントが不要です。撮影にはカメラの許可が必要です。カメラが使えない場合は右上の「…」から写真を取り込めます。通知は設定画面から有効にできます。家族の共有のみiCloudへのサインインが必要です。2台の端末で招待を承諾した後、一覧の詳細から選んだ1枚を送れます。既存の写真が自動で共有されることはありません。

## Appleの案内

[アプリの登録](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/) ／ [アップロード](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) ／ [外部テスターの招待](https://developer.apple.com/jp/help/app-store-connect/test-a-beta-version/invite-external-testers/) ／ [CloudKitスキーマ](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema) ／ [暗号化の申告](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)
