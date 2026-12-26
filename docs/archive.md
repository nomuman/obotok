# 資料の対応表と再現方法

初版の企画資料、調査、実験、検討の変更点を一か所で参照できるようにまとめた。HTMLの単体版はダウンロードしてブラウザで開く。文献リンクの閲覧時のみ通信が必要。

## 保存したもの

| 成果 | 完成版 | 編集用のデータと手順 |
|---|---|---|
| 4場面の試作、WebP比較、5 GB容量計算 | [Obotok-Demo.html](../artifacts/Obotok-Demo.html) | [画面](../src/demo.html)、[画像と容量の比較](../src/extras.py)、[単体化](../tools/build_demo.py) |
| リーンキャンバス、体験、収益と保管、反証の計画 | [Obotok-LeanCanvas.pdf](../artifacts/Obotok-LeanCanvas.pdf) | [前半](../src/plan.html)、[後半](../src/plan2.html)、[印刷用ビルド](../tools/layout.py) |
| 背景調査と探索記録 | [Obotok-Research.html](../artifacts/Obotok-Research.html) | [調査の索引](../research/README.md)、[3層の解説データ](../research/digest.json)、[Markdown生成](../tools/findings.py) |
| 24か所の引用・訳とURL | [Obotok-Sources.html](../artifacts/Obotok-Sources.html) | [抜粋](../research/extracts.json)、[書誌情報](../research/docmeta.json) |
| 初回の検証記録一式 | [Obotok-Checks.zip](../artifacts/Obotok-Checks.zip) | [設計と反例](design.md)、[状態遷移の検査](../checks/README.md)、[WebP実験](../webptest/README.md)、[レビュー](../review/report.md)、[調査](../research/map.md) |
| ユーザー数別の月次収支 | [Obotok-Calculator.html](../artifacts/Obotok-Calculator.html) | [試算](../economics/README.md)、[比較表](../economics/results.md)、[シナリオ](../economics/scenarios.csv) |

公開版の調査HTMLとZIPでは検索手段の表記を一般化した。調査HTMLは単体で読めるよう、埋め込み表示用のタッチイベント転送と表示レベルの自動保存を外した。調査は取得時点の記録。原典の全文を配布していないため、当時の表示テキストを含む完全な再取得はできない。出典URL、論文名、該当箇所、短い抜粋と説明を収録した。取得に失敗した資料も調査の経過として記載した。個人の書類、認証情報、私的な作業記録は含まない。

## 発想の手順

[oogiri-lab](https://github.com/nomuman/oogiri-lab) の問いの逆算を、冷蔵庫の紙や提出用の封筒に当てはめた。[tsukurikata](https://github.com/nomuman/tsukurikata) の観察・抽象化・逆転・省略・発想・実験で案を作り、HABUKUの観点で「利用者が撮影後にしなければならないこと」を一つずつ削った。紙を手放す判断や、訂正の取り消しは本人に残す。文献の探索、三者のレビューと反例検査の対応は下記と末尾の出典を参照。

## 判断が変わったところ

- 最初は専用の写真置き場と検索が出発点。紙を撮ると冷蔵庫で目に入る機会が消えることから、将来の質問と準備できる時を加えた。取り得る案は[設計記録](design.md)と[企画](concept.md)に残した。
- [初期案](../review/brief.txt)を、3つの視点から別々に机上検討した。[入力のひな型](../review/initial.json)、[入力作成](../review/make.py)、[採点データ](../review/panel.json)、[結果JSON](../review/report.json)、[閲覧用HTML](../review/report.html)を収録。採点に用いた出典は[評価記録](../review/report.md)に記載。空海75、デカルト74、佐藤雅彦72。人物の著作や発言をもとにした観点の名前で、本人の参加・評価・推薦を示さない。
- 朝に用意できる物と凍らせる物を分け、中止の条件を通知の先頭に置いた。新旧の紙の改訂が競合するときは、撮影順で決めず確認を求める。改良後の再採点や家庭での効果測定はしていない。
- 保存コストを減らすときの判断材料として、[元の架空画像と圧縮結果](../webptest/fixtures/)を24ファイル、[測定明細](../webptest/fields.csv)を120行残した。元の解像度で品質を下げ、再読取の結果を確認する案にした。
- 紙を減らす構想には[修正前の最短反例](../checks/before-result.json)と[修正後の検査結果](../checks/after-result.json)がある。旧版の復元成功を新版の確認に使わない。
- 無料の件数制限と有料の復元機能を分け、どちらが申込理由になるか調べる。料金は未確定。[有料率・解約後の保管・決済料](../economics/README.md)の感度を確認できる。

## 再現手順

リポジトリの先頭から実行。Python 3.11以上とNode.js 20以上で、保存された結果をネットワークなしで確認できる。

```sh
python3 tools/verify.py
node economics/test.js
node economics/export.js --check
```

単体HTMLと比較表を作り直す場合は下記を使う。同名の出力を更新する。

```sh
python3 tools/build_demo.py
python3 tools/build_calculator.py
python3 tools/findings.py
node economics/export.js
```

画面の動作確認とPDFの再出力にはPython版PlaywrightとChromiumを使用する。既にインストールしたChromiumがあれば環境変数 CHROMIUM_BIN で指定できる。

```sh
python3 -m pip install playwright
python3 -m playwright install chromium
python3 tools/demo_test.py
python3 tools/layout.py
```

WebPの新規画像生成とOCRには別途Inkscape、ImageMagick、Tesseract等が必要。[再現条件](../webptest/README.md)を参照。初版に用いた画像は fixtures に固定し、再実行の中間画像は work に分ける。紙の有限モデルは [checks](../checks/README.md) を参照。実機、実際の暗号化、復元性能、課金、家庭での実験はテスト範囲外。

## 出典と権利

- LINE Seed JP は LY Corporation のフォント。[SIL Open Font License 1.1](../licenses/LINE-Seed-JP-OFL.txt) を同梱。
- 有限モデル検査に [HANREI](https://github.com/nomuman/hanrei) を使用。[該当するMIT表記](../licenses/HANREI.txt)。
- 文献調査に [imozuru](https://github.com/nomuman/imozuru-codex) を使用。[該当するMIT表記](../licenses/imozuru.txt)。
- 初期レビューに [SHISAKU](https://github.com/nomuman/shisaku) を使用。[該当するMIT表記](../licenses/SHISAKU.txt)。
- 論文、製品名、引用は各権利者に帰属する。上記ライセンスは該当部分に適用される。企画全体に対する新たなライセンスは指定していない。
