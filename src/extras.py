from pathlib import Path
from base64 import b64encode
s=Path('src/demo.html').read_text()
s=s.replace('</style>','''.cropView{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(275px,100%),1fr));gap:18px;max-width:800px;margin-bottom:14px}.cropView svg{display:block;width:100%;border-radius:12px;margin:8px 0 3px}.cropView b{color:var(--ink)}.sim{max-width:600px;display:grid;grid-template-columns:1fr auto;gap:7px 20px;align-items:center;font-size:14px;margin:0 0 15px}.sim input{grid-column:1/-1;width:100%;accent-color:var(--g);height:28px}.sim output{color:var(--g);font-weight:bold}.sim div{grid-column:1/-1;padding:14px;border-radius:14px;background:#dfeee3}footer details[open]{padding-bottom:10px}</style>''')
extras='''<details id="quality"><summary>WebPで小さな数字はどう変わる？</summary><p>品質60で圧縮した架空のおたより。受付番号の同じ部分を、保存した画像から拡大しています。正解は「K-58174」。</p><div class="cropView">'''
for k,t,n in [('webp60','原寸　28.5 kB','K-58174'),('half60','縦横半分　12.4 kB','K-S8174')]:
 data=b64encode(Path(f'webptest/fixtures/school_{k}.webp').read_bytes()).decode()
 extras+=f'<div><b>{t}</b><svg viewBox="662 752 164 55" role="img" aria-label="{t}で保存した受付番号の拡大"><image x="0" y="0" width="1536" height="1152" href="data:image/webp;base64,{data}"/></svg>文字認識の結果　{n}</div>'
extras+='''</div><p>画像サイズはこの見本1枚の値です。4枚の計24欄を比べたところ、原寸は全欄一致、縦横半分は4欄で誤読。既知の位置を切り出して英数字・記号を照合しました。実際に撮った写真や日本語本文の精度はまだ分かりません。</p></details>
<details id="storage"><summary>5 GBには、何枚残せる？</summary><p>まず実際の容量が分からないので、数字を動かして試せます。1枚の容量には縮小画像や読取情報も含めてください。別世代の履歴に使う分は計算に含みません。</p>
<div class="sim">
<label for="size">1枚あたりの想定容量</label><output id="sz"></output><input id="size" type="range" min="50" max="2000" value="250" step="50">
<label for="num">ひと月の撮影枚数</label><output id="nm"></output><input type="range" id="num" min="10" max="300" value="60" step="10">
<div id="total" aria-live="polite"></div></div>
<p>1 GBは100万kBとして計算。実際の容量は紙の細かさや写真の背景で変わります。プランの保存可能枚数を保証する数値ではありません。</p></details>'''
s=s.replace('<details><summary>このデモで',extras+'<details><summary>このデモで').replace('</script>','''function calc(){const a=+$('size').value,n=+$('num').value,N=Math.floor(5000000/a);$('sz').textContent=a+' kB';$('nm').textContent=n+' 枚';$('total').textContent='5 GBで約'+N.toLocaleString('ja-JP')+'枚。年間の使用量は約'+(a*n*12/1000000).toFixed(2)+' GBです。'}$('size').oninput=calc;$('num').oninput=calc;calc();</script>''')
Path('build/demo-complete.html').write_text(s)
