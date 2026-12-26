"""Create four synthetic Japanese scenes, save WebP variants and audit each field."""
import csv, math, os, subprocess as sp
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
os.chdir(Path(__file__).resolve().parent)
work=Path('work')
work.mkdir(exist_ok=True)
os.environ.update(OMP_THREAD_LIMIT='1',MAGICK_THREAD_LIMIT='1')
cases=[
 ('school','みどり学園　夏の行事予定','保護者の皆さまへ　出欠のご連絡をお願いします。',-1.4,'#f6f5ee','#264969',
 [('提出期限','2026/06/18'),('実施日','2026/07/03'),('集合時刻','08:45'),('解散時刻','15:30'),('受付番号','K-58174'),('申込コード','NJ8432')]),
 ('device','卓上送風機　製品銘板','ご使用の前に取扱説明書をよくお読みください。',1.8,'#d5d9da','#23272b',
 [('型番','FN-5028K'),('製造番号','M3485627'),('製造年月','2025-08'),('定格電圧','100V'),('部品番号','PX-97B'),('管理番号','DS78241')]),
 ('food','焼菓子　バターサブレ','開封後はお早めにお召し上がりください。',-2.1,'#efe1bd','#633722',
 [('賞味期限','2026.09.18'),('製造日','2026.06.17'),('包装時刻','14:52'),('製造ロット','L87635'),('工場番号','TK-24'),('商品番号','48392716')]),
 ('city','あおば市　手続きのご案内','受付窓口にて申請書と本人確認書類をご提示ください。',0.8,'#efefec','#263a39',
 [('申請期限','2026-10-31'),('交付予定日','2026-11-16'),('受付開始','09:00'),('受付終了','16:45'),('照会番号','R-57382'),('通知番号','26780492')])]
def run(*args,**kw):
    return sp.run([str(x) for x in args],check=True,stdout=sp.PIPE,**kw).stdout
def render(case):
    key,title,sub,a,paper,ink,fields=case
    svg=work/(key+'.svg')
    s=f'''<svg width="1536" height="1152" xmlns="http://www.w3.org/2000/svg">
    <defs><linearGradient id="light" x1="0" y1="0" x2="1" y2="0.6">
    <stop offset="0%" stop-color="#2c2111" stop-opacity=".35"/>
    <stop offset="58%" stop-color="white" stop-opacity=".02"/>
    <stop offset="100%" stop-color="#332e24" stop-opacity=".22"/></linearGradient></defs>
    <rect width="1536" height="1152" fill="#826e5f"/>
    <g transform="rotate({a},768,576)" fill="{ink}" font-family="Noto Sans CJK JP">
    <rect x="145" y="62" width="1260" height="1040" fill="#45392d"/>
    <rect x="138" y="54" width="1260" height="1040" fill="{paper}"/>
    <text x="245" y="184" font-size="52" font-weight="bold">{title}</text>
    <text x="245" y="256" font-size="27">{sub}</text>
    <path d="M245 296 H1280" stroke="{ink}" stroke-width="3"/>
    <text x="245" y="1018" font-size="21">試験用の架空データ　記載されている日付や番号はすべて見本です。</text>'''
    boxes=[]
    for j,((lab,val),size) in enumerate(zip(fields,[42,32,26,22,18,15])):
        y=384+j*102
        s+=f'''<text x="270" y="{y}" font-size="27">{lab}</text>
        <text x="705" y="{y}" font-family="Liberation Sans" font-size="{size}">{val}</text>
        <path d="M245 {y+30} H1280" stroke="{ink}" stroke-opacity=".4"/>'''
        b=math.radians(a)
        cy=y-0.345*size
        mid=705+0.278*len(val)*size
        cy+=math.sin(b)*(mid-768)
        boxes.append((lab,val,size,650,round(cy-0.58*size-11),int(len(val)*size*.74)+110,round(1.16*size+22)))
    svg.write_text(s+'</g><rect width="1536" height="1152" fill="url(#light)"/></svg>',encoding='utf8')
    png=work/(key+'.png')
    src=work/(key+'.jpg')
    run('inkscape',svg,'--export-filename='+str(png))
    run('magick',png,'-alpha','off','-blur','0x0.65','-seed','937','-attenuate','0.17','+noise','Gaussian','-sampling-factor','4:2:0','-quality','90',src)
    jobs=[]
    for mode,w,q in modes:
        out=src
        if q:
            out=work/(key+'_'+mode+'.webp')
            run('magick',src,'-resize',str(w)+'x','-quality',q,out)
        # Decode once. Each field is localized from the known design, independent of OCR.
        decoded=work/(key+'_'+mode+'.png')
        run('magick',out,decoded)
        for lab,val,size,x,y,bw,bh in boxes:
            x,y,bw,bh=[round(v*w/1536) for v in (x,y,bw,bh)]
            jobs.append((decoded,f'{bw}x{bh}+{x}+{y}',mode,key,out.stat().st_size,lab,val,size))
    return jobs
def read(job):
    decoded,geom,mode,key,n,lab,val,size=job
    crop=run('magick',decoded,'-crop',geom,'+repage','-resize','200%','-colorspace','Gray','png:-')
    got=run('tesseract','stdin','stdout','-l','eng','--psm','7',input=crop,stderr=sp.DEVNULL).decode().strip()
    return [mode,key,n,lab,val,size,got,int(got==val)]
modes=[('jpeg90',1536,None),('webp35',1536,35),('webp60',1536,60),('webp80',1536,80),('half60',768,60)]
def save(file,header,rows):
    with open(file,'w',encoding='utf-8-sig',newline='') as f:
        w=csv.writer(f)
        w.writerow(header)
        w.writerows(rows)
with ThreadPoolExecutor(4) as pool:
    jobs=[j for scene in pool.map(render,cases) for j in scene]
    results=list(pool.map(read,jobs))
save('fields.csv',['mode','scene','bytes','field','truth','source_font_px','ocr','exact'],results)
summary=[]
for mode,width,q in modes:
    rows=[r for r in results if r[0]==mode]
    sizes=dict((r[1],r[2]) for r in rows)
    summary.append([mode,width,width*3//4,len(sizes),sum(sizes.values())/len(sizes),min(sizes.values()),max(sizes.values()),sum(r[-1] for r in rows),len(rows),sum(r[-1] for r in rows if r[5]<=18)])
    print(summary[-1])
save('summary.csv',['mode','width','height','images','mean_bytes','min_bytes','max_bytes','exact','total','exact_small_of_8'],summary)
