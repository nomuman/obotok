"""Embed the model and Japanese font into a single offline page."""
from pathlib import Path
from base64 import b64encode
r=Path(__file__).resolve().parents[1]
s=(r/'economics/index.html').read_text()
s=s.replace('<style>', '<style>/*'+(r/'licenses/LINE-Seed-JP-OFL.txt').read_text()+'*/')
s=s.replace('../assets/LINESeedJP-Regular.woff2','data:font/woff2;base64,'+b64encode((r/'assets/LINESeedJP-Regular.woff2').read_bytes()).decode())
s=s.replace('<script src="model.js"></script>','<script>'+ (r/'economics/model.js').read_text()+'</script>')
s=s.replace('<a href="README.md">計算式・出典・未計上項目</a>　<a href="scenarios.csv" download>標準条件の比較CSV</a>', '''<details><summary>計算式と公表単価</summary>
<p>受取額 ＝ 有料人数 ×（月額と年額の月換算の加重平均）×（1 ÷ 1.10 − 手数料率）。ここから保管・操作料、全利用者と有料会員に応じた運営費、固定費、広告費、人件費を引きます。初期開発や外部監査などの一時費用、返金、追加採用は別途必要です。</p>
<p>平均保管量 × 2 × 有料人数 ×（1 ＋ 月次解約率 × 3）を保管。無料分10 GBを除き、GB単位で切り上げて0.0185ドルを乗じます。A操作は月300回、B操作は月1,000回を有料1人につき見込み、全体の無料枠100万回・1,000万回を超えると各100万回ごとに4.50ドル・0.36ドル。端末内処理を前提に外部AIの従量費は含みません。</p>
<p><a href="https://developers.cloudflare.com/r2/pricing/">R2</a>　<a href="https://developer.apple.com/jp/support/payment-options-on-the-app-store-in-japan/">App Store</a>　<a href="https://support.google.com/googleplay/android-developer/answer/112622?hl=ja">Google Play</a>　<a href="https://www.nta.go.jp/taxes/shiraberu/taxanswer/shohi/6303.htm">国税庁</a></p></details>''')
s=s.replace('<p class="note"><details>', '<details class="note">').replace('</details></p>','</details>')
(r/'artifacts/Obotok-Calculator.html').write_text(s)
