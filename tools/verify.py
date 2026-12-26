"""Verify the published data without downloading private documents or web pages."""
import csv, json, re, subprocess, sys, zipfile
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit
ROOT=Path(__file__).resolve().parents[1]
def load(path):
    return json.loads((ROOT/path).read_text(encoding='utf8'))
def rows(path):
    with (ROOT/path).open(encoding='utf-8-sig',newline='') as f:
        return list(csv.DictReader(f))
def verify():
    for version,exit_code in [('before',1),('after',0)]:
        result=subprocess.run([sys.executable,'model.py',version+'.json'],cwd=ROOT/'checks',capture_output=True)
        assert result.returncode==exit_code and json.loads(result.stdout)==load('checks/'+version+'-result.json'),version
    print('Both model-checking results reproduced.')
    fields,summary=rows('webptest/fields.csv'),rows('webptest/summary.csv')
    assert len(fields)==120 and len(summary)==5
    for c in summary:
        mode=c['mode']
        part=[f for f in fields if f['mode']==mode]
        sizes={}
        for f in part:
            scene=f['scene']
            name=scene+('.jpg' if mode=='jpeg90' else '_'+mode+'.webp')
            sizes[scene]=(ROOT/'webptest/fixtures'/name).stat().st_size
            assert sizes[scene]==int(f['bytes']) and int(f['exact'])==(f['truth']==f['ocr'])
        assert len(sizes)==4 and len(part)==24
        assert sum(sizes.values())/4==float(c['mean_bytes'])
        assert sum(int(f['exact']) for f in part)==int(c['exact'])
        assert sum(int(f['exact']) for f in part if int(f['source_font_px'])<=18)==int(c['exact_small_of_8'])
    print('120 fields, 20 encoded images, 5 summaries matched.')
    refs={x['file']:x['url'] for x in load('research/docmeta.json').values()}
    extracts=load('research/extracts.json')
    quotes=[q for claim in extracts['claims'] for q in claim['quotes']]
    assert len(extracts['claims'])==6 and len(quotes)==24 and len(refs)==23
    assert set(refs)==set(q['file'] for q in quotes)
    class Links(HTMLParser):
        def __init__(self):
            super().__init__()
            self.urls=[]
        def handle_starttag(self,tag,attrs):
            if tag=='a':
                self.urls.append(dict(attrs).get('href',''))
    for name,n in [('Sources',24),('Research',76)]:
        parser=Links()
        parser.feed((ROOT/f'artifacts/Obotok-{name}.html').read_text())
        assert sum(url in refs.values() for url in parser.urls)>=n
        assert set(refs.values()).issubset(parser.urls)
    assert len([json.loads(l) for l in (ROOT/'research/queries.jsonl').read_text().splitlines()])==28
    print('All 23 sources linked from the reports. This does not check live web content.')
    with zipfile.ZipFile(ROOT/'artifacts/Obotok-Checks.zip') as z:
        assert len(z.namelist())==18 and z.testzip() is None
        assert all(not x.startswith('/') and '..' not in Path(x).parts for x in z.namelist())
    assert len(rows('economics/scenarios.csv'))==72
    for path in ROOT.rglob('*.md'):
        if {'build','.git','node_modules','.venv'} & set(path.parts):continue
        for href in re.findall(r'\]\(([^)]+)\)',path.read_text()):
            link=urlsplit(href.strip('<>'))
            if link.scheme or not link.path:continue
            target=(path.parent/unquote(link.path)).resolve()
            assert target.is_relative_to(ROOT) and target.exists(),(path,href)
    print('Archive integrity, scenario count and Markdown paths matched.')
if __name__=='__main__':
    verify()
