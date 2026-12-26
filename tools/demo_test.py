from layout import *
with sync_playwright() as p:
 b=browser(p)
 for w in (390,1280,320):
  page=b.new_page(viewport={'width':w,'height':860})
  errors=[]
  page.on('pageerror',lambda e:errors.append(str(e)))
  page.goto((D/'Obotok-Demo.html').as_uri())
  page.evaluate('document.fonts.ready')
  def snap(k):
   page.wait_for_timeout(275)
   assert page.evaluate("document.body.scrollWidth")<=w

  def click(t):page.get_by_role('button',name=t).first.click()
  def choose(i):page.locator('#tabs button').nth(i).click();click('見本を撮る')
  snap(0);click('見本を撮る');click('前夜だと');assert '水曜' in page.locator('.rem').inner_text();snap(1)
  click('元の時刻');assert '木曜' in page.locator('.rem').inner_text()
  choose(1);click('案内紙を手');snap(2)
  for i in range(3):page.locator('input').nth(i).check()
  assert '候補に' in page.locator('.rem').inner_text()
  click('ページ追加');assert '残して' in page.locator('.rem').inner_text()
  choose(2);page.locator('#alias').fill('寝室のやつ');click('これ。');assert '寝室のやつ' in page.locator('.rem').inner_text();click('呼び名を忘れる')
  page.locator('#tabs button').nth(3).click();snap(3);click('見本を撮る');click('もう食べた');assert 'もう出ません' in page.locator('.rem').inner_text();click('元に戻す');click('最初に戻す')
  page.locator('#storage summary').click()
  assert '20,000' in page.locator('#total').inner_text()
  page.locator('#size').fill('500')
  assert '10,000' in page.locator('#total').inner_text()
  assert not errors, errors
  page.close()
  print('passed',w)
 for x in ['Sources','Research']:
  pg=b.new_page(viewport={'width':390,'height':900})
  pg.goto((D/('Obotok-'+x+'.html')).as_uri()); pg.evaluate('document.fonts.ready')
  print(x,pg.locator('figure a').count(),pg.evaluate('document.body.scrollWidth'),pg.locator('body').inner_text()[:260])
  if x=='Sources':
   pg.get_by_text('この資料を外したら？').first.scroll_into_view_if_needed()
   print(pg.locator('section').filter(has_text='この資料を外したら？').first.inner_text()[:350])
  else: pg.locator('details.s summary').first.click()
  assert pg.evaluate('document.body.scrollWidth')<=390
  assert pg.locator('figure a').count()==(24 if x=='Sources' else 76)
  pg.close()
 for w in (320,390,1280,375):
  page=b.new_page(viewport={'width':w,'height':880})
  errors=[]
  page.on('pageerror',lambda e: errors.append(str(e)))
  page.goto((ROOT/('artifacts/Obotok-Calculator.html' if w==375 else 'economics/index.html')).as_uri())
  page.evaluate('document.fonts.ready')
  assert page.evaluate('document.body.scrollWidth')<=w
  assert '-265,133' in page.locator('#profit').inner_text()
  page.locator('[data-n="100000"]').click()
  assert '138,425' in page.locator('#profit').inner_text()
  page.locator('#gb').fill('5')
  assert '65,831' in page.locator('#profit').inner_text()
  page.locator('form summary').click()
  page.locator('[name="fee"]').fill('26')
  assert '-13,369' in page.locator('#profit').inner_text()
  page.locator('[name="mau"]').fill('-1')
  assert '入力' in page.locator('#profit').inner_text()
  page.locator('#reset').click()
  assert '69,200' in page.locator('#threshold').inner_text()
  assert not errors, errors
  print('economics passed',w)
  page.close()
 b.close()
