import { DurableObject } from 'cloudflare:workers'
import { Buffer } from 'node:buffer'
import { page } from '../pages.mjs'
import { purchase, notice } from './apple.mjs'
import { DAY, MAX_BYTES, digest, equal, isID, bytes, entitled, expires, allowInvite, reconcile, budgetStep } from './rules.mjs'

const headers = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
}
const fail = (error, status = 400) => ({error, status})
const denied = () => fail('denied',403)
const conflict = () => fail('changed',409)
const limited = () => fail('capacity',429)
const unavailable = () => fail('unavailable',503)
const gone = () => fail('gone',410)
const response = value => Response.json(value, { status: value.status || 200, headers })
const houseFor = (env, slot) => env.HOUSES.getByName(slot)
const budget = (env, slot, action) => env.BUDGET.getByName('r2-standard').take({slot,action})
const enrollment = ['create','peek','join','claim','checkout','requestRecovery','completeRecovery']
const reads = ['status','list','get']
const actions = new Set([...enrollment,...reads,'cancel','invite','withdraw','deputy','rotate','leave','close','put','erase',
  'beginRecovery','approveRecovery','cancelRecovery'])
const realms = { '/v2/apple-production': 'Production', '/v2/apple-sandbox': 'Sandbox' }

async function bodyOf(request, max) {
  if (!request.body || Number(request.headers.get('Content-Length')) > max) return null
  const reader = request.body.getReader()
  const parts = []
  let size = 0
  for (;;) {
    const {value,done} = await reader.read()
    if (done) break
    if ((size += value.byteLength) > max) {
      await reader.cancel()
      return null
    }
    parts.push(value)
  }
  try { return JSON.parse(Buffer.concat(parts).toString('utf8')) } catch { return null }
}

async function handle(request, env) {
  const url = new URL(request.url)
  if (url.protocol !== 'https:' || url.search) return fail('url')
  if (request.method !== 'POST' || request.headers.has('Origin')) return denied()
  if (request.headers.get('Content-Type')?.split(';')[0] !== 'application/json') return fail('format',415)
  if (Object.hasOwn(realms, url.pathname)) {
    const body = await bodyOf(request, 65_536)
    let tx
    try { tx = await notice(body?.signedPayload, realms[url.pathname]) }
    catch { return fail('invalid') }
    if (!tx) return {}
    return env.PLANS.getByName(tx.realm + '/' + tx.original).apply(tx, null)
  }
  const action = url.pathname.slice(4)
  if (!url.pathname.startsWith('/v2/') || !actions.has(action)) return fail('unknown',404)
  if (!env.PHOTOS && !['status','leave','close','cancel','withdraw'].includes(action)) return unavailable()
  const limiter = enrollment.includes(action) ? env.ENROLL : reads.includes(action) ? env.READS : env.WRITES
  if (!(await limiter.limit({ key: request.headers.get('CF-Connecting-IP') || 'unknown' })).success) return fail('busy',429)
  const large = action === 'rotate' || action === 'completeRecovery'
  const body = await bodyOf(request, action === 'put' ? 540_000 : large ? 320_000 : 90_000)
  if (!body || !isID(body.group) || !['Production','Sandbox'].includes(body.realm)) return fail('invalid')
  if (!['peek','requestRecovery'].includes(action) && (!isID(body.member) || !bytes(body.auth,32))) return denied()
  const slot = body.realm + '/' + body.group
  const house = houseFor(env, slot)
  if (action === 'claim') {
    let tx
    try { tx = await purchase(body.receipt, body.realm) } catch { return fail('purchase',422) }
    const target = await house.perform('authorize', {member: body.member, auth: body.auth})
    if (target.error) return target
    return env.PLANS.getByName(tx.realm + '/' + tx.original).apply(tx, {
      slot, member: body.member, token: target.token, transfer: body.transfer === true
    })
  }
  return house.perform(action, body)
}

export default {
  async fetch(request, env) {
    try {
      if (request.method === 'GET') {
        const url = new URL(request.url)
        const html = url.protocol === 'https:' && !url.search && page(url.pathname)
        if (html) return new Response(html, {headers: {...headers, 'Content-Type':'text/html; charset=utf-8'}})
      }
      return response(await handle(request,env))
    } catch { return response(unavailable()) }
  }
}

export class Budget extends DurableObject {
  async take(command) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const record = budgetStep(await this.ctx.storage.get('ledger'), command, Date.now())
      if (!record) return false
      await this.ctx.storage.put('ledger',record)
      return true
    })
  }
}

export class Plan extends DurableObject {
  async apply(tx, target) {
    return this.ctx.blockConcurrencyWhile(async () => {
      try {
        const old = await this.ctx.storage.get('plan')
        const current = reconcile(old?.tx, tx)
        const until = current.voided ? Math.min(current.voided,current.until) : current.until
        let binding = old?.binding
        if (target) {
          if (current.token !== tx.token && !target.transfer) return fail('transfer',409)
          const move = binding && (binding.slot !== target.slot || binding.member !== target.member)
          if (move || !binding) {
            if (until <= Date.now() || tx.id !== current.id || tx.voided || tx.until <= Date.now()) return fail('expired',409)
            if ((move || target.token !== tx.token) && !target.transfer) return fail('transfer',409)
            const canUse = await houseFor(this.env,target.slot).check(target.member,current.original)
            if (canUse.error) return canUse
            if (move && binding.slot !== target.slot) {
              const previous = await houseFor(this.env,binding.slot).update(current.original,binding.member,0)
              if (previous.error && previous.error !== 'gone') return previous
            }
            binding = {slot: target.slot, member: target.member}
          }
        }
        await this.ctx.storage.put('plan',{tx:current,binding})
        await this.ctx.storage.setAlarm(Math.max(Date.now() + DAY, current.until + 91 * DAY))
        if (!binding) return {}
        const result = await houseFor(this.env,binding.slot).update(current.original,binding.member,until)
        if (!target && result.error === 'gone') return {}
        return result
      } catch { return unavailable() }
    })
  }

  async alarm() {
    await this.ctx.blockConcurrencyWhile(async () => {
      const plan = await this.ctx.storage.get('plan')
      if (!plan || plan.tx.until + 91 * DAY <= Date.now()) await this.ctx.storage.deleteAll()
      else await this.ctx.storage.setAlarm(plan.tx.until + 91 * DAY)
    })
  }
}

function participant(input, epoch) {
  if (!bytes(input.publicKey,32) || !bytes(input.tag,32) || !bytes(input.box,48 + 32 * epoch)) return null
  return {
    id: input.member, publicKey: input.publicKey, tag: input.tag, box: input.box,
    auth: digest(input.auth), token: crypto.randomUUID()
  }
}

function endMembership(h, removed, now) {
  h.members = h.members.filter(m => m.id !== removed)
  if (h.deputy === removed) h.deputy = null
  h.recovery = null
  if (h.checkout?.member === removed) h.checkout = null
  if (h.payer === removed) {
    h.plan = null
    h.payer = null
    h.until = Math.min(h.until, now)
  }
}

function advanceKeys(h,boxes) {
  const next = h.epoch + 1
  if (next > 1024 || h.members.some(m => !bytes(boxes?.[m.id],48 + 32 * next))) return false
  for (const m of h.members) m.box = boxes[m.id]
  h.epoch = next
  h.revision++
  h.rotate = false
  h.invite = null
  h.recovery = null
  return true
}

function publicMembers(h) {
  return h.members.map(({id,publicKey,tag}) => ({id,publicKey,tag}))
}

function status(h, me) {
  const r = h.recovery
  const recovery = r && r.end > Date.now() && (me.id === h.deputy || me.id === h.owner) ? {
    hash:r.hash, end:r.end, approved:!!r.box,
    candidate:me.id === h.deputy ? r.candidate : undefined
  } : null
  return {
    owner: h.owner, deputy: h.deputy ?? null, epoch: h.epoch, revision: h.revision, rotate: h.rotate,
    members: publicMembers(h), recovery,
    box: me.box, until: h.until, expires: expires(h), payer: h.payer,
    invited: (h.invite?.end || 0) > Date.now()
  }
}

export class House extends DurableObject {
  get storage() { return this.ctx.storage }
  get sql() { return this.storage.sql }

  async save(h) {
    const cleanup = h.closed || this.sql.exec('SELECT 1 FROM pictures WHERE ready = 0 LIMIT 1').toArray().length
    const next = h.closed ? Date.now() + 1000 : Math.min(expires(h),h.invite?.end ?? Infinity,
      h.recovery?.end ?? Infinity,cleanup ? Date.now() + 60_000 : Infinity)
    if (next !== await this.storage.getAlarm()) await this.storage.setAlarm(next)
    await this.storage.put('house',h)
  }

  async check(member,original) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const h = await this.storage.get('house')
      if (!h || h.closed || expires(h) <= Date.now() || !h.members.some(m => m.id === member)) return gone()
      if (h.plan !== original && entitled(h, Date.now())) return fail('paid',409)
      if (!await budget(this.env,h.slot,'hold')) return limited()
      return {}
    })
  }

  async update(original,member,until) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const h = await this.storage.get('house')
      const now = Date.now()
      if (!h || h.closed || expires(h) <= now) return gone()
      if (h.plan !== original) {
        if (until <= now) return {}
        if (entitled(h,now)) return fail('paid',409)
        if (!h.members.some(m => m.id === member)) return gone()
      }
      if (until > now) {
        if (!await budget(this.env,h.slot,'confirm')) return limited()
        h.plan = original
        h.payer = member
        h.checkout = null
      } else {
        if (!until) { h.plan = null; h.payer = null }
        h.invite = null
      }
      h.until = until || Math.min(h.until || now, now)
      await this.save(h)
      return {until:h.until}
    })
  }

  async perform(action, b) {
    return this.ctx.blockConcurrencyWhile(async () => {
      try { return await this.run(action,b) } catch { return unavailable() }
    })
  }

  async recover(h,action,b,now) {
    const r = h.recovery
    if (!r || !h.deputy || r.deputy !== h.deputy || r.end <= now || !bytes(b.proof,32)
        || !equal(r.hash,digest(b.proof)) || !bytes(b.auth,32) || !bytes(b.publicKey,32)) return denied()
    const authHash = digest(b.auth)
    if (r.candidate && (!equal(authHash,r.candidate.authHash) || r.candidate.publicKey !== b.publicKey)) return denied()
    if (action === 'requestRecovery') {
      if (!r.candidate) {
        if (h.members.some(m => m.publicKey === b.publicKey || equal(m.auth,authHash))) return denied()
        r.candidate = {authHash,publicKey:b.publicKey}
        h.revision++
        await this.save(h)
      }
      const grant = r.box ? {
        owner:h.owner, epoch:h.epoch, revision:h.revision, members:publicMembers(h), box:r.box
      } : null
      return {end:r.end,grant}
    }
    if (!r.box || !r.candidate || b.member !== h.owner || !bytes(b.tag,32)) return denied()
    if (b.revision !== h.revision || h.epoch + h.members.length > 1024) return conflict()
    const owner = h.members.find(m => m.id === h.owner)
    if (!owner || !advanceKeys(h,b.boxes)) return conflict()
    Object.assign(owner,{auth:authHash,publicKey:b.publicKey,tag:b.tag})
    if (h.checkout?.member === h.owner) h.checkout = null
    h.deputy = null
    await this.save(h)
    return status(h,owner)
  }

  async run(action,b) {
    const h = await this.storage.get('house')
    const now = Date.now()
    if (!h) {
      if (action !== 'create') return gone()
      const member = participant(b,1)
      if (!member) return fail('invalid')
      this.sql.exec('CREATE TABLE IF NOT EXISTS pictures (seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, author TEXT NOT NULL, epoch INTEGER NOT NULL, size INTEGER NOT NULL, thumb INTEGER NOT NULL, created INTEGER NOT NULL, ready INTEGER NOT NULL)')
      this.sql.exec('CREATE INDEX IF NOT EXISTS by_state ON pictures(ready,seq)')
      this.sql.exec('CREATE TABLE IF NOT EXISTS totals (only_row INTEGER PRIMARY KEY CHECK(only_row=1), allocated INTEGER NOT NULL CHECK(allocated>=0), used INTEGER NOT NULL CHECK(used>=0), count INTEGER NOT NULL CHECK(count>=0 AND count<=allocated))')
      this.sql.exec('INSERT OR IGNORE INTO totals VALUES (1,0,0,0)')
      this.sql.exec('CREATE TRIGGER IF NOT EXISTS reserve_picture AFTER INSERT ON pictures BEGIN UPDATE totals SET allocated=allocated+1, used=used+NEW.size, count=count+NEW.ready; END')
      this.sql.exec('CREATE TRIGGER IF NOT EXISTS publish_picture AFTER UPDATE OF ready ON pictures BEGIN UPDATE totals SET count=count+NEW.ready-OLD.ready; END')
      this.sql.exec('CREATE TRIGGER IF NOT EXISTS forget_picture AFTER DELETE ON pictures BEGIN UPDATE totals SET allocated=allocated-1, used=used-OLD.size, count=count-OLD.ready; END')
      const home = {
        slot: b.realm + '/' + b.group, created: now, owner: member.id, members: [member],
        epoch: 1, revision: 1, until: 0, rotate: false
      }
      await this.save(home)
      return status(home,member)
    }
    if (h.closed || expires(h) <= now) return gone()
    if (action === 'requestRecovery' || action === 'completeRecovery') return this.recover(h,action,b,now)
    const me = action === 'peek' ? null : h.members.find(m => m.id === b.member && equal(m.auth, digest(b.auth)))
    if (action === 'peek' || (action === 'join' && !me)) {
      if (!allowInvite(h,now) || h.rotate || !h.invite || h.invite.end <= now || !bytes(b.proof,32)
          || !equal(h.invite.hash,digest(b.proof))) return denied()
      if (action === 'peek') return {box:h.invite.box, epoch:h.epoch}
      const member = participant(b,h.epoch)
      if (!member || b.epoch !== h.epoch || h.members.some(m => m.id === b.member)) return conflict()
      h.members.push(member)
      h.recovery = null
      h.invite = null
      h.revision++
      await this.save(h)
      return status(h,member)
    }
    if (!me) return denied()
    const owner = me.id === h.owner
    if (action === 'status' || action === 'create' || action === 'join') return status(h,me)
    if (action === 'authorize') return {token:me.token}
    if (action === 'checkout') {
      if (entitled(h,now)) return fail('paid',409)
      if (h.checkout && h.checkout.end > now && h.checkout.member !== me.id) return fail('checkout',409)
      if (!await budget(this.env,h.slot,'hold')) return limited()
      h.checkout = {member:me.id,end:now + 900_000}
      await this.save(h)
      return {token:me.token}
    }
    if (action === 'cancel') {
      if (h.checkout?.member === me.id) {
        if (!h.until) await budget(this.env,h.slot,'release')
        h.checkout = null
        await this.save(h)
      }
      return {}
    }
    if (action === 'deputy') {
      if (!owner) return denied()
      if (h.revision !== b.revision || (b.deputy !== null && h.rotate)) return conflict()
      if (b.deputy !== null && (b.deputy === h.owner || !h.members.some(m => m.id === b.deputy))) return denied()
      h.deputy = b.deputy
      h.recovery = null
      h.revision++
    } else if (action === 'beginRecovery') {
      if (me.id !== h.deputy || owner) return denied()
      if (b.revision !== h.revision || h.epoch + h.members.length > 1024 || h.recovery?.end > now) return conflict()
      if (typeof b.hash !== 'string' || !/^[a-f0-9]{64}$/.test(b.hash)) return fail('invalid')
      h.recovery = {hash:b.hash,deputy:me.id,end:Math.min(expires(h),now + 900_000)}
      h.revision++
    } else if (action === 'approveRecovery') {
      const r = h.recovery
      if (me.id !== h.deputy || owner || !r || r.deputy !== me.id || r.end <= now || !r.candidate
          || r.box || !equal(r.hash,b.hash) || !equal(r.candidate.authHash,b.authHash)
          || r.candidate.publicKey !== b.publicKey) return denied()
      if (b.revision !== h.revision) return conflict()
      if (!bytes(b.box,80 + h.epoch * 32)) return fail('invalid')
      r.box = b.box
      h.revision++
    } else if (action === 'cancelRecovery') {
      if ((!owner && me.id !== h.deputy) || !h.recovery || !equal(h.recovery.hash,b.hash)) return denied()
      h.recovery = null
      h.revision++
    } else if (action === 'invite' || action === 'withdraw') {
      if (!owner) return denied()
      h.invite = null
      if (action === 'invite') {
        if (!allowInvite(h,now) || h.rotate || b.epoch !== h.epoch) return conflict()
        if (!bytes(b.box,60 + 32 * h.epoch) || !/^[0-9a-f]{64}$/.test(b.hash) || typeof b.hash !== 'string') return fail('invalid')
        h.invite = {hash:b.hash,box:b.box,end:Math.min(now + DAY,expires(h))}
      }
    } else if (action === 'leave') {
      if (owner) return denied()
      endMembership(h,me.id,now)
      h.revision++
      h.rotate = true
      h.invite = null
    } else if (action === 'rotate') {
      if (!owner) return denied()
      if (b.revision !== h.revision || h.epoch >= 1024 || (!b.remove && !h.rotate)) return conflict()
      if (b.remove && (b.remove === me.id || !h.members.some(m => m.id === b.remove))) return conflict()
      if (b.remove) endMembership(h,b.remove,now)
      if (!advanceKeys(h,b.boxes)) return fail('invalid')
    } else if (action === 'close') {
      if (!owner) return denied()
      h.closed = true
      h.members = []
      h.deputy = null
      h.recovery = null
      h.invite = null
      await this.save(h)
      return {}
    } else return this.photos(action, b, h, me)
    await this.save(h)
    return action === 'leave' ? {} : status(h,h.members.find(m => m.id === me.id))
  }

  keys(h,id) {
    const name = h.slot + '/' + id
    return ['primary/' + name, 'reserve/' + name]
  }

  usage() {
    return this.sql.exec('SELECT allocated, used, count FROM totals WHERE only_row=1').one()
  }

  async prepareStorageChange() {
    const next = Date.now() + 60_000
    if ((await this.storage.getAlarm() ?? Infinity) > next) await this.storage.setAlarm(next)
  }

  async photos(action,b,h,me) {
    if (action === 'list') {
      const before = b.before ?? Number.MAX_SAFE_INTEGER
      if (!Number.isSafeInteger(before) || before < 1) return fail('invalid')
      const items = this.sql.exec('SELECT seq,id,author,epoch,created FROM pictures WHERE ready = 1 AND seq < ? ORDER BY seq DESC LIMIT 80',before).toArray()
      const {count,used} = this.usage()
      return {items,count,used}
    }
    if (!isID(b.photo)) return fail('invalid')
    const row = this.sql.exec('SELECT * FROM pictures WHERE id = ?',b.photo).toArray()[0]
    const keys = this.keys(h,b.photo)
    if (action === 'get') {
      if (!row?.ready) return gone()
      const range = b.small === true ? {offset:0,length:row.thumb} : {offset:row.thumb,length:row.size - row.thumb}
      for (const key of keys) {
        if (!await budget(this.env,h.slot,'read')) return limited()
        try {
          const object = await this.env.PHOTOS.get(key,{range})
          if (!object) continue
          const data = Buffer.from(await object.arrayBuffer())
          if (data.length === range.length) return {box:data.toString('base64')}
        } catch {}
      }
      return unavailable()
    }
    if (action === 'erase') {
      if (!row) return {}
      if (me.id !== h.owner && me.id !== row.author) return denied()
      await this.prepareStorageChange()
      this.sql.exec('UPDATE pictures SET ready = 0 WHERE id = ?',b.photo)
      await this.env.PHOTOS.delete(keys)
      this.sql.exec('DELETE FROM pictures WHERE id = ?',b.photo)
      return {}
    }
    if (action !== 'put' || !entitled(h,Date.now())) return fail('expired',403)
    if (h.rotate || b.epoch !== h.epoch) return conflict()
    if (row) return row.ready && row.author === me.id ? {} : conflict()
    const image = bytes(b.image,29,300_028)
    const thumb = bytes(b.thumb,29,65_564)
    if (!image || !thumb) return fail('invalid')
    const size = image.length + thumb.length
    const {allocated,used} = this.usage()
    if (allocated >= 50_000 || used + size > MAX_BYTES) return fail('full',413)
    if (!await budget(this.env,h.slot,'write')) return limited()
    await this.prepareStorageChange()
    this.sql.exec('INSERT INTO pictures(id,author,epoch,size,thumb,created,ready) VALUES (?,?,?,?,?,?,0)',
      b.photo,me.id,h.epoch,size,thumb.length,Date.now())
    const data = Buffer.concat([thumb,image])
    const written = await Promise.allSettled(keys.map(key => this.env.PHOTOS.put(key,data)))
    if (written.some(result => result.status !== 'fulfilled' || !result.value)) return unavailable()
    this.sql.exec('UPDATE pictures SET ready = 1 WHERE id = ?',b.photo)
    return {}
  }

  async alarm() {
    await this.ctx.blockConcurrencyWhile(async () => {
      const h = await this.storage.get('house')
      if (!h) return
      const now = Date.now()
      if (h.invite && h.invite.end <= now) h.invite = null
      if (h.recovery && h.recovery.end <= now) h.recovery = null
      if (expires(h) <= now) h.closed = true
      try {
        const rows = this.sql.exec(h.closed ? 'SELECT id FROM pictures LIMIT 250' :
          'SELECT id FROM pictures WHERE ready = 0 LIMIT 250').toArray()
        if (rows.length) {
          await this.env.PHOTOS.delete(rows.flatMap(r => this.keys(h,r.id)))
          this.storage.transactionSync(() => {
            for (const row of rows) this.sql.exec('DELETE FROM pictures WHERE id = ?',row.id)
          })
        }
        if (h.closed && !this.usage().allocated) {
          await budget(this.env,h.slot,'release')
          await this.storage.deleteAll()
          return
        }
        await this.save(h)
      } catch {
        await this.storage.setAlarm(Date.now() + 300_000)
      }
    })
  }
}
