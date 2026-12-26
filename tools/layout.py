from pathlib import Path
from playwright.sync_api import sync_playwright
import json,re,base64,html
F=Path('assets/LINESeedJP-Regular.woff2')
import os
ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)
D=ROOT/'artifacts'
Path('build').mkdir(exist_ok=True)
def embed(s):
 return s.replace('/*OFL*/','/*'+Path('licenses/LINE-Seed-JP-OFL.txt').read_text()+'*/').replace('FONTDATA',base64.b64encode(F.read_bytes()).decode())
def browser(p):
 return p.chromium.launch(executable_path=os.environ.get('CHROMIUM_BIN'),args=['--disable-gpu','--disable-dev-shm-usage'])
def plan():
 m=json.load(open('research/docmeta.json'))
 s=embed(Path('src/plan.html').read_text()+Path('src/plan2.html').read_text())
 for k,r in m.items():s=s.replace('@'+k+'@',html.escape(r['url'],quote=True))
 Path('build/printable.html').write_text(s)
 with sync_playwright() as p:
  b=browser(p)
  page=b.new_page(viewport={'width':1200,'height':846})
  page.goto(Path('build/printable.html').resolve().as_uri());page.evaluate('document.fonts.ready');page.emulate_media(media='print')
  print(page.evaluate('''Array.from(document.querySelectorAll('section'),s=>[s.scrollHeight,[...s.children].map(c=>[c.className||c.tagName,Math.round(c.offsetTop),Math.round(c.offsetHeight),Math.round(c.offsetTop+c.offsetHeight)])])'''))
  print(page.evaluate('''Array.from(document.querySelectorAll('article'),a=>[a.scrollHeight-a.clientHeight,a.innerText.slice(0,10)])'''))
  page.pdf(path=str(D/'Obotok-LeanCanvas.pdf'),print_background=True,prefer_css_page_size=True)
  b.close()
if __name__=='__main__':plan()
