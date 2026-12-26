# map: camera-memory

問い: 撮るだけで、必要な情報と次の行動を、間に合う時に取り出せるか。

題: 自分の忘れ方を学ぶカメラ

読み: じぶん わすれかた まなぶ

最初の検索語: intention offloading / おたより 撮影 持ち物 提出期限

## 調査の論点
- [x] 記憶を外に預ける技術と家庭向け実装の知見はどの媒体に集まるか — 根拠あり　sources/gilbert-2023-review.md 20行 「Individuals have systematic biases in their offloading strategies that are stable over time.」 / sources/adamczyk-2004-interruption.txt 349行 「Interruption timing had a significant main effect on a subject’s reported frustration and annoyance」
- [x] 「とにかく写真を撮っておけば」後で思い出せるか。撮影の効果と限界は何か — 一部のみ　sources/henkel-2014-photo.md 45行 「they remembered fewer objects…their subsequent recognition and detail memory was not impaired」 / sources/barasch-2017-choice.md 47行 「recognized more of what they saw and less of what they heard」 / sources/lurie-2025-saving.md 41行 「Memory was consistently worse for images saved by any of these methods.」 / sources/gilbert-2015-offload.md 13行 「albeit with weak effect size…Setting external reminders improved performance」
- [x] 行動の機会に合わせた手がかりと通知の頻度は、行動や負担をどう変えるか — 一部のみ　sources/rogers-2016-association.md 67行 「74%, 29 out of 39…42%, 16 out of 38」 / sources/fitz-2019-batching.txt 657行 「participants whose notifications were batched three times a day also experienced lower inattention」 / sources/muench-2017-triggers.md 14行 「when (delivered), (4) how much (frequency, intensity)…alert fatigue and habituation」 / sources/adamczyk-2004-interruption.txt 349行 「Interruption timing had a significant main effect on a subject’s reported frustration and annoyance」
- [x] 「自分の忘れ方を学習するカメラ」で、自信や操作履歴を忘却の証拠とみなせるか — 一部のみ　sources/sachdeva-2024-confidence.md 58行 「perceptual confidence was associated with the first measure but not the second」
- [x] 園の紙、家庭書類、物の置き場所、お菓子の期限管理は既存製品でどこまでできるか — 根拠あり　sources/print-organizer.md 56行 「持ち物・提出期限・行事を抽出…前日・当日の2段階」 / sources/docpocket.md 53行 「バックアップと復元の機能」 / sources/glancekeep.md 53行 「what it is and where it went」 / sources/snaplog.md 54行 「We analyze your recent photos and suggest relevant questions.」 / sources/fraidy.md 56行 「商品名と期限を自動入力」
- [x] 紙の原本、食品の表示、圧縮と暗号化で、失ってはいけない情報は何か — 一部のみ　sources/nta-1119.md 14行 「確定申告期限等から5年間…医療費の領収書の保存も不要」 / sources/maff-dates.md 267行 「安全に食べられる期限…おいしく食べられる期限」 / sources/caa-labels.txt 466行 「開封後までの期限を保証しているものではありません」 / sources/e2ee.md 50行 「Apple will not have the encryption keys to help you recover it」 / sources/webp.md 43行 「lossy and lossless compression」 / sources/cwebp.md 82行 「a small factor produces a smaller file with lower quality」 / sources/aead.md 47行 「do not guarantee the secrecy of associated data」 / sources/cloud.md 33行 「$0.0185 / GB-month…January 1, 2027」
## 用語
- 意図の外部化（intention offloading）— [Outsourcing Memory to External Tools: A Review of ‘Intention Offloading’](https://pmc.ncbi.nlm.nih.gov/articles/PMC9971128/)
- 合図の連想 — [Reminders Through Association](https://pmc.ncbi.nlm.nih.gov/articles/PMC5510470/)
- まとめて通知 — [Batching smartphone notifications can improve well-being](https://static1.squarespace.com/static/57a40c19414fb54f51f8095f/t/614a55faa7b89e25f4e48ad1/1632261627146/2019%2Bfitz%2Bbatching.pdf#page=4)
## 人
- Sam J. Gilbert — [Strategic offloading of delayed intentions into the external environment](https://pmc.ncbi.nlm.nih.gov/articles/PMC4448673/)
- Todd Rogers・Katherine Milkman — [Reminders Through Association](https://pmc.ncbi.nlm.nih.gov/articles/PMC5510470/)
- Piotr Adamczyk・Brian Bailey — [If Not Now, When?: The Effects of Interruption at Different Moments Within Task Execution](https://interruptions.net/literature/Adamczyk-CHI04-p271-adamczyk.pdf#page=1)
## 媒体
- 心理学誌・PMC、PubMed。割り込み研究はCHI、製品は配信ストア、日本の制度と食品表示は国税庁・農林水産省・消費者庁の公表資料。
## 原文（sources/）
|論文・資料|ファイル|元の URL|どこから来たか（周・動き）|
|---|---|---|---|
|〔論文〕 Outsourcing Memory to External Tools: A Review of ‘Intention Offloading’|gilbert-2023-review.md|https://pmc.ncbi.nlm.nih.gov/articles/PMC9971128/|１周・用語|
|〔論文〕 Strategic offloading of delayed intentions into the external environment|gilbert-2015-offload.md|https://pmc.ncbi.nlm.nih.gov/articles/PMC4448673/|１周・総説の参考文献|
|〔論文〕公開抄録 Point-and-shoot memories: the influence of taking photos on memory for a museum tour.|henkel-2014-photo.md|https://pubmed.ncbi.nlm.nih.gov/24311477/|１周・用語|
|〔論文〕公開抄録 Photographic Memory: The Effects of Volitional Photo Taking on Memory for Visual and Auditory Aspects of an Experience.|barasch-2017-choice.md|https://pubmed.ncbi.nlm.nih.gov/28650721/|２周・反例か隣接分野|
|〔論文〕公開抄録 The cost of saving: How photos and screenshots impair memory.|lurie-2025-saving.md|https://pubmed.ncbi.nlm.nih.gov/40195208/|２周・反例か隣接分野|
|〔論文〕 Reminders Through Association|rogers-2016-association.md|https://pmc.ncbi.nlm.nih.gov/articles/PMC5510470/|１周・用語|
|〔論文〕 Batching smartphone notifications can improve well-being|fitz-2019-batching.txt|https://static1.squarespace.com/static/57a40c19414fb54f51f8095f/t/614a55faa7b89e25f4e48ad1/1632261627146/2019%2Bfitz%2Bbatching.pdf#page=4|１周・用語|
|〔論文〕 If Not Now, When?: The Effects of Interruption at Different Moments Within Task Execution|adamczyk-2004-interruption.txt|https://interruptions.net/literature/Adamczyk-CHI04-p271-adamczyk.pdf#page=1|２周・通知研究の参考文献|
|〔論文〕公開抄録 Intention offloading: Domain-general versus task-specific confidence signals.|sachdeva-2024-confidence.md|https://pubmed.ncbi.nlm.nih.gov/38381314/|１周・用語|
|〔公式〕製品説明 プリント整理 - 保育園・幼稚園のおたより管理 - Google Play のアプリ|print-organizer.md|https://play.google.com/store/apps/details?hl=ja&id=com.kozawamoeki.childrenprint|１周・用語|
|〔公式〕製品説明 Fraidy・賞味期限リマインダーApp Store掲載情報|fraidy.md|https://apps.apple.com/jp/app/eatbee/id6781208606|２周・反例か隣接分野|
|〔公式〕製品説明 ‎GlanceKeep: Where Did I Put It App - App Store|glancekeep.md|https://apps.apple.com/us/app/glancekeep-where-did-i-put-it/id6807378541|２周・反例か隣接分野|
|〔公式〕製品説明 ‎SnapLog - AI Photo Memoryアプリ - App Store|snaplog.md|https://apps.apple.com/jp/app/snaplog-ai-photo-memory/id6756169539|２周・反例か隣接分野|
|〔公式〕製品説明 書類整理アプリ 書類ポケット｜必要な書類をすぐ探せる｜sanzaka株式会社|docpocket.md|https://sanzaka.co.jp/products-docpocket/|２周・反例か隣接分野|
|〔公式〕公的資料 No.1119 医療費控除に関する手続について｜国税庁|nta-1119.md|https://www.nta.go.jp/taxes/shiraberu/taxanswer/shotoku/1119.htm|１周・用語|
|〔公式〕公的資料 期限表示について教えてください。：農林水産省|maff-dates.md|https://www.maff.go.jp/j/heya/kodomo_sodan/0309/02.html|２周・反例か隣接分野|
|〔公式〕公的資料 別添　食品期限表示の設定のためのガイドライン|caa-labels.txt|https://www.caa.go.jp/policies/policy/food_labeling/food_labeling_act/assets/food_labeling_cms201_260401_30.pdf#page=23|２周・反例か隣接分野|
|〔論文〕 More Than a Text Message: Dismantling Digital Triggers to Curate Behavior Change in Patient-Centered Health Interventions|muench-2017-triggers.md|https://pmc.ncbi.nlm.nih.gov/articles/PMC5466696/|２周・反例か隣接分野|
|〔公式〕Tink Authenticated Encryption with Associated Data (AEAD)  ／  Tink  ／  Google for Developers|aead.md|https://developers.google.com/tink/aead|追補・保存|
|〔公式〕Appleの高度なデータ保護の例 iCloud data security overview - Apple Support|e2ee.md|https://support.apple.com/en-us/102651|追補・保存|
|〔公式〕R2 Standard 新規従量契約 Pricing · Cloudflare R2 docs|cloud.md|https://developers.cloudflare.com/r2/pricing/|追補・保存|
|〔公式〕WebP Compression Techniques  ／  WebP  ／  Google for Developers|webp.md|https://developers.google.com/speed/webp/docs/compression?hl=en|追補・保存|
|〔公式〕cwebp の非可逆設定 cwebp  ／  WebP  ／  Google for Developers|cwebp.md|https://developers.google.com/speed/webp/docs/cwebp|追補・保存|
## 次の手がかり
- 同じ通知数での比較と紙の復元試験。家庭における失敗を現場で確認。