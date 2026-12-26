"""Turn all three levels of research notes into browsable GitHub Markdown."""
from pathlib import Path
import json
r=Path(__file__).resolve().parents[1]/'research'
data=json.loads((r/'digest.json').read_text())
refs={m['file']:m for m in json.loads((r/'docmeta.json').read_text()).values()}
lines=['# '+data['title'],data['question'],data['stopped']]
def link(q):
    ref=refs[q['file']]
    return '['+ref['name']+'・'+str(q['line'])+'行]('+ref['url']+')'
def put(items):
    for s in items:
        lines.append(s['text']+'　'+' / '.join(link(q) for q in s['quotes']))
for level,title in zip(data['levels'].values(),['暮らしから考える','研究と設計を結ぶ','限界と反例を読む']):
    lines.append('## '+title)
    put(level['summary'])
    for group,key in [('terms','term'),('answers','claim'),('quiz','q')]:
        for a in level[group]:
            lines.append('### '+a[key])
            put(a['answer'] if group=='quiz' else a['sentences'])
lines.append('## 研究者と研究分野')
put(data['people_places'])
lines.append('## 調査で残った問い')
lines.append('\n'.join('- '+x for x in data['unresolved']))
(r/'findings.md').write_text('\n\n'.join(lines)+'\n')
