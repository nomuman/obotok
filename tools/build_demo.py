"""Build the standalone offline prototype from source. No network required."""
from pathlib import Path
import os, runpy, base64
os.chdir(Path(__file__).resolve().parents[1])
Path('build').mkdir(exist_ok=True)
runpy.run_path('src/extras.py')
template=Path('build/demo-complete.html').read_text()
data=base64.b64encode(Path('assets/LINESeedJP-Regular.woff2').read_bytes()).decode()
license_text=Path('licenses/LINE-Seed-JP-OFL.txt').read_text()
page=template.replace('/*OFL*/','/*'+license_text+'*/').replace('FONTDATA',data)
page=page.replace('font:16px/1.6','overflow-wrap:anywhere;font:16px/1.6')
Path('artifacts/Obotok-Demo.html').write_text(page)
