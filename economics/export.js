'use strict';
const fs = require('node:fs');
const path = require('node:path');
const {sizes, scenarios, estimate, threshold} = require('./model.js');
const all = Object.entries(scenarios).flatMap(([scenario, params]) =>
  sizes.map(mau => ({scenario, ...estimate({...params, mau})})));
const csv = [Object.keys(all[0]).join(','),
  ...all.map(row => Object.values(row).map(n =>
    typeof n === 'number' ? Number(n.toFixed(4)) : n).join(','))].join('\n') + '\n';
const yen = value => Math.round(value).toLocaleString('ja-JP');
const table = [
  '# 月間利用者数と収支の早見表', '',
  '日本での提供を仮定した月額換算。金額は円。前提は[収支モデル](README.md)を参照。', '',
  '## 有料比率3%のとき', '',
  '| MAU | 有料 | 税込売上 | 税・手数料控除後 | R2保管＋操作 | その他運営費 | 開発人件費前 | 月30万円を引いた後 |',
  '|---:|---:|---:|---:|---:|---:|---:|---:|',
  ...sizes.map(mau => {
    const r = estimate({mau});
    return '| ' + [mau, r.paid, r.gross, r.proceeds, r.storage + r.ops,
      r.service + r.fixed + r.ads, r.beforeLabor, r.afterLabor].map(yen).join(' | ') + ' |';
  }), '',
  '## 条件を変えたとき', '',
  '最後の2列は100人刻みで月次収支が初めてゼロ以上になるMAU。100万人までに達しない場合は「範囲外」。', '',
  '| 条件 | 1万人・人件費前 | 10万人・人件費前 | 10万人・人件費後 | 分岐MAU・人件費前 | 分岐MAU・人件費後 |',
  '|---|---:|---:|---:|---:|---:|',
];
const labels = {low:'有料1%',base:'基準 3%',high:'有料5%',full:'平均5 GB',highFee:'手数料26%',
    stress:'有料1%・5 GB・手数料26%',annualOnly:'全員が年払い',monthlyOnly:'全員が月払い'};
for (const [k,p] of Object.entries(scenarios)) {
  const v = estimate({...p,mau:100000});
  table.push('| ' + labels[k] + ' | ' + [estimate(p).beforeLabor,v.beforeLabor,v.afterLabor,
    threshold(p,'beforeLabor'),threshold(p)].map(n=>n===null?'範囲外':yen(n)).join(' | ') + ' |');
}
table.push('', '各列を円単位で丸めたため合計が1円ずれることがある。詳細は[全72行のCSV](scenarios.csv)。', '');
for (const [name, value] of [['scenarios.csv',csv],['results.md',table.join('\n')]]) {
  const target = path.join(__dirname,name);
  if (process.argv.includes('--check')) {
    require('node:assert/strict').equal(fs.readFileSync(target,'utf8'),value,name+' is stale');
  } else fs.writeFileSync(target,value);
}
