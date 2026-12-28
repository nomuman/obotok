import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { registerHooks } from 'node:module'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { DAY, MAX_BYTES, digest } from './rules.mjs'

const hook = registerHooks({
  resolve(name, context, next) {
    if (name !== 'cloudflare:workers') return next(name, context)
    const source = 'export class DurableObject { constructor(ctx,env) { this.ctx=ctx; this.env=env } }'
    return {shortCircuit:true,url:'data:text/javascript,'+encodeURIComponent(source)}
  }
})
const {default: worker, House, Plan, Budget} = await import('./index.mjs')
hook.deregister()

const b64 = size => randomBytes(size).toString('base64')
const participant = (realm='Production',group=randomUUID()) => ({
  realm, group, member:randomUUID(), auth:b64(32), publicKey:b64(32), tag:b64(32), box:b64(80)
})

function storage(t) {
  const db = new DatabaseSync(':memory:')
  t.after(() => db.close())
  const keys = new Map()
  let alarm
  return {
    get: name => structuredClone(keys.get(name)),
    put: (name,data) => keys.set(name,structuredClone(data)),
    getAlarm: () => alarm,
    setAlarm: time => { alarm = time },
    deleteAll() { keys.clear(); alarm = null },
    transactionSync(fn) {
      db.exec('BEGIN')
      try { fn(); db.exec('COMMIT') }
      catch (e) { db.exec('ROLLBACK'); throw e }
    },
    sql: {
      exec(query,...args) {
        const rows = db.prepare(query).all(...args)
        return {toArray: () => rows, one() { assert.equal(rows.length,1); return rows[0] }}
      }
    }
  }
}

function fixture(t) {
  const env = {}
  const photos = new Map()
  function namespace(Type) {
    const instances = new Map()
    return {
      getByName(name) {
        if (!instances.has(name)) {
          const ctx={storage:storage(t),blockConcurrencyWhile:fn=>fn()}
          instances.set(name,new Type(ctx,env))
        }
        return instances.get(name)
      }
    }
  }
  const limiter = {limit:()=>({success:true})}
  Object.assign(env,{
    HOUSES:namespace(House), BUDGET:namespace(Budget), PLANS:namespace(Plan),
    ENROLL:limiter, WRITES:limiter, READS:limiter,
    PHOTOS:{
      async put(name,data) { photos.set(name,Buffer.from(data)); return {} },
      async get(name,{range:{offset,length}}) {
        const data=photos.get(name)
        if(data) return {arrayBuffer:()=>Uint8Array.from(data.subarray(offset,offset+length)).buffer}
      },
      async delete(keys) { for (const key of keys) photos.delete(key) }
    }
  })
  const slot = p => p.realm+'/'+p.group
  const house = p => env.HOUSES.getByName(slot(p))
  const post = async (action,p,fields={},code=200) => {
    const request = new Request('https://example.test/v2/'+action,{
      method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...p,...fields})
    })
    const res = await worker.fetch(request,env)
    const body = await res.json()
    assert.equal(res.status,code,action+' '+(body.error||''))
    return body
  }
  const bind = async p => {
    const token = (await post('checkout',p)).token
    const id = randomUUID()
    const tx = {realm:p.realm,original:digest(id),id:digest(id),purchased:Date.now(),signed:Date.now(),
      until:Date.now()+30*DAY,voided:0,token}
    const plan = env.PLANS.getByName(p.realm+'/'+tx.original)
    const target = {slot:slot(p),member:p.member,token,transfer:false}
    assert.equal((await plan.apply(tx,target)).until,tx.until)
    return {tx,plan,target}
  }
  const invite = async a => {
    const proof = b64(32)
    const box = b64(92)
    await post('invite',a,{hash:digest(proof),box,epoch:1})
    return {proof,box}
  }
  return {env,photos,house,post,bind,slot,invite}
}

test('one member pays, single use invitations, six members, payer departure and replacement', async t => {
  const {post,bind,invite} = fixture(t)
  const a = participant()
  const initial = await post('create',a)
  assert.equal(initial.members[0].auth,undefined)
  assert.equal(initial.members[0].token,undefined)
  const b = participant(a.realm,a.group)
  const {proof,box} = await invite(a)
  assert.equal((await post('peek',{group:a.group,realm:a.realm,proof})).box,box)
  await post('join',b,{proof,epoch:1})
  await post('join',participant(a.realm,a.group),{proof,epoch:1},403)
  await post('checkout',b)
  await post('checkout',a,{},409)
  const {tx,plan} = await bind(b)
  assert.equal((await post('status',a)).payer,b.member)
  await post('checkout',a,{},409)
  for(let i=2;i<6;i++) {
    const {proof} = await invite(a)
    await post('join',participant(a.realm,a.group),{proof,epoch:1})
  }
  await post('invite',a,{box,hash:digest(proof),epoch:1},409)
  await post('leave',b)
  await post('list',b,{},403)
  const status = await post('status',a)
  assert.equal(status.rotate,true)
  assert.equal(status.payer,null)
  assert.ok(status.until<=Date.now() && status.expires===status.until+90*DAY)
  await plan.apply({...tx,id:digest(randomUUID()),purchased:tx.purchased+1,until:tx.until+DAY},null)
  assert.equal((await post('status',a)).until,status.until)
  await bind(a)
  const picture = {photo:randomUUID(),epoch:1,image:b64(48),thumb:b64(38)}
  await post('put',a,picture,409)
  const boxes = Object.fromEntries(status.members.map(m=>[m.id,b64(112)]))
  await post('rotate',a,{boxes,revision:status.revision})
  await post('put',a,picture,409)
  await post('put',a,{...picture,epoch:2})
  assert.equal((await post('list',a)).count,1)
})

test('reserve bytes on partial upload, clean orphans, read a backup, enforce capacity and purge', async t => {
  const {env,post,bind,photos,house} = fixture(t)
  const a=participant()
  await post('create',a)
  const first={photo:randomUUID(),image:b64(375),thumb:b64(51),epoch:1}
  await post('put',a,first,403)
  await bind(a)
  const original=env.PHOTOS.put
  env.PHOTOS.put=(name,data)=>name.startsWith('reserve/')?Promise.reject(Error()):original(name,data)
  await post('put',a,first,503)
  await post('get',a,{photo:first.photo},410)
  assert.equal(photos.size,1)
  assert.deepEqual(await post('list',a),{items:[],count:0,used:426})
  const h=house(a)
  await h.alarm()
  assert.equal(photos.size,0)
  assert.deepEqual(await post('list',a),{items:[],count:0,used:0})
  env.PHOTOS.put=original
  await post('put',a,first)
  await post('put',a,first)
  assert.equal(photos.size,2)
  assert.equal((await post('list',a)).used,426)
  photos.delete([...photos.keys()].find(k=>k.startsWith('primary/')))
  assert.equal((await post('get',a,{photo:first.photo})).box,first.image)
  assert.equal((await post('get',a,{photo:first.photo,small:true})).box,first.thumb)
  const nearlyFull=randomUUID()
  h.sql.exec('INSERT INTO pictures (id,author,epoch,size,thumb,created,ready) VALUES (?,?,1,?,51,?,1)',
    nearlyFull,a.member,MAX_BYTES-852,Date.now())
  await post('put',a,{...first,photo:randomUUID()})
  assert.equal((await post('list',a)).used,MAX_BYTES)
  await post('put',a,{...first,photo:randomUUID()},413)
  await post('erase',a,{photo:nearlyFull})
  assert.equal((await post('list',a)).used,852)
  await post('close',a)
  await post('list',a,{},410)
  await h.alarm()
  assert.equal(photos.size,0)
  assert.equal(h.storage.get('house'),undefined)
  assert.deepEqual(env.BUDGET.getByName('r2-standard').ctx.storage.get('ledger').holds,{})
})

test('restore requires a current transaction and explicit transfer, with access stopping in the old group', async t => {
  const {post,bind,slot} = fixture(t)
  const a=participant(), b=participant()
  for(const p of [a,b]) await post('create',p)
  const {tx,plan}=await bind(a)
  const target={member:b.member,slot:slot(b),token:(await post('checkout',b)).token}
  assert.equal((await plan.apply(tx,target)).error,'transfer')
  const renewal={...tx,id:digest(randomUUID()),purchased:tx.purchased+1000,until:tx.until+DAY}
  await plan.apply(renewal,null)
  target.transfer=true
  assert.equal((await plan.apply(tx,target)).error,'expired')
  assert.equal((await post('status',a)).until,renewal.until)
  assert.equal((await plan.apply(renewal,target)).until,renewal.until)
  assert.ok((await post('status',a)).until<=Date.now())
  assert.equal((await post('status',b)).until,renewal.until)
  const refund={...renewal,voided:Date.now(),signed:renewal.signed+1000}
  await plan.apply(refund,null)
  await plan.apply(renewal,target)
  assert.equal((await post('status',b)).until,refund.voided)
})

test('no storage means no new charges and no photo uploads', async t => {
  const {env,post}=fixture(t)
  const a=participant()
  delete env.PHOTOS
  for(const route of ['create','checkout','claim','put','get']) await post(route,a,{},503)
})

async function recoveryFixture(t, size=3) {
  const f = fixture(t)
  const owner=participant()
  await f.post('create',owner)
  const others=[]
  for (let i=1;i<size;i++) {
    const m=participant(owner.realm,owner.group)
    await f.post('join',m,{proof:(await f.invite(owner)).proof,epoch:1})
    others.push(m)
  }
  const [deputy,other]=others
  const status = p => f.post('status',p)
  const appoint = async (person=deputy) => f.post('deputy',owner,{
    deputy:person?.member ?? null,revision:(await status(owner)).revision
  })
  const replacement={...participant(owner.realm,owner.group),member:owner.member}
  const proof=b64(32)
  const hash=digest(proof)
  const begin=async () => f.post('beginRecovery',deputy,{hash,revision:(await status(deputy)).revision})
  const request=(code=200) => f.post('requestRecovery',replacement,{proof},code)
  const approve=async () => {
    const current=await status(deputy)
    return f.post('approveRecovery',deputy,{hash,revision:current.revision,...current.recovery.candidate,
      box:b64(80+32*current.epoch)})
  }
  const finish=async (grant,code=200,fields={}) => {
    const boxes=Object.fromEntries(grant.members.map(m=>[m.id,b64(48+32*(grant.epoch+1))]))
    return f.post('completeRecovery',replacement,{boxes,proof,revision:grant.revision,...fields},code)
  }
  return {...f,owner,deputy,other,others,status,appoint,replacement,proof,hash,begin,request,approve,finish}
}

test('only owner may choose one existing deputy; replacement, removal, and exit revoke pending invitations',async t => {
  const {post,owner,deputy,other,status,appoint,begin,request,hash}=await recoveryFixture(t)
  const {revision}=await status(owner)
  for (const bad of [owner.member,randomUUID(),undefined,'',true]) await post('deputy',owner,{deputy:bad,revision},403)
  await post('deputy',deputy,{deputy:other.member,revision},403)
  await post('beginRecovery',deputy,{hash,revision},403)
  const appointed=await appoint()
  assert.equal(appointed.deputy,deputy.member)
  await post('deputy',owner,{deputy:other.member,revision},409)
  for (const person of [owner,other]) await post('beginRecovery',person,{hash,revision:appointed.revision},403)
  for (const route of ['invite','close','rotate','withdraw','deputy']) await post(route,deputy,{},403)
  await begin()
  await request()
  assert.equal((await status(owner)).recovery.candidate,undefined)
  assert.equal((await status(other)).recovery,null)
  await post('cancelRecovery',other,{hash},403)
  await appoint(other)
  await request(403)
  await post('beginRecovery',deputy,{hash,revision:(await status(owner)).revision},403)
  await appoint()
  await begin()
  await appoint(null)
  await request(403)
  await appoint()
  await begin()
  await post('leave',deputy)
  const left=await status(owner)
  assert.equal(left.deputy,null)
  assert.equal(left.recovery,null)
  await request(403)
})

test('recovery replaces the original credentials once, preserving six slots, subscription, authorship and encrypted images',async t => {
  const {post,owner,deputy,other,others,status,bind,replacement,appoint,proof,hash,begin,request,approve,finish}=await recoveryFixture(t,6)
  const {tx,plan}=await bind(owner)
  const picture={photo:randomUUID(),image:b64(80),thumb:b64(48),epoch:1}
  await post('put',owner,picture)
  await appoint()
  const state=await begin()
  assert.ok(state.recovery.end>Date.now() && state.recovery.end<=Date.now()+900_000)
  await post('peek',owner,{proof},403)
  await post('requestRecovery',replacement,{proof:b64(32)},403)
  await post('requestRecovery',owner,{proof},403)
  assert.equal((await request()).grant,null)
  assert.equal((await request()).grant,null)
  await post('requestRecovery',replacement,{proof,auth:b64(32)},403)
  await post('requestRecovery',replacement,{proof,publicKey:b64(32)},403)
  await post('completeRecovery',replacement,{proof},403)
  const initial=await status(deputy)
  const base={hash,revision:initial.revision,...initial.recovery.candidate,box:b64(112)}
  for (const p of [other,owner]) await post('approveRecovery',p,base,403)
  await post('approveRecovery',deputy,{...base,authHash:digest(b64(32))},403)
  await post('approveRecovery',deputy,{...base,publicKey:b64(32)},403)
  await post('approveRecovery',deputy,{...base,box:b64(111)},400)
  await post('approveRecovery',deputy,{...base,revision:1},409)
  await approve()
  await post('approveRecovery',deputy,base,403)
  const grant=(await request()).grant
  assert.equal(grant.members.length,6)
  assert.ok(grant.members.every(m=>!m.auth && !m.token && !m.box))
  assert.equal((await status(owner)).payer,owner.member)
  await post('status',replacement,{},403)
  await finish(grant,409,{boxes:{}})
  await finish(grant,409,{revision:1})
  await finish(grant,403,{member:deputy.member})
  await finish(grant,403,{proof:b64(32)})
  await finish(grant,403,{auth:b64(32)})
  await finish(grant,403,{publicKey:b64(32)})
  const done=await finish(grant)
  assert.equal(done.deputy,null)
  assert.equal(done.recovery,null)
  assert.equal(done.epoch,2)
  assert.equal(done.owner,owner.member)
  assert.equal(done.payer,owner.member)
  assert.equal(done.until,tx.until)
  assert.equal(done.members.length,6)
  assert.equal(done.members.find(m=>m.id===owner.member).publicKey,replacement.publicKey)
  for (const m of others) assert.equal((await status(m)).epoch,2)
  for (const action of ['get','status','close','invite','rotate','deputy','erase']) await post(action,owner,{photo:picture.photo},403)
  await request(403)
  await finish(grant,403)
  assert.equal((await post('get',replacement,{photo:picture.photo})).box,picture.image)
  assert.equal((await post('list',deputy)).items[0].author,owner.member)
  await post('put',replacement,{...picture,photo:randomUUID()},409)
  await post('put',replacement,{...picture,photo:randomUUID(),epoch:2})
  await plan.apply({...tx,id:digest(randomUUID()),purchased:tx.purchased+1,until:tx.until+DAY},null)
  assert.equal((await status(replacement)).until,tx.until+DAY)
  await post('deputy',replacement,{deputy:other.member,revision:done.revision})
})

test('pending recovery expires or is revoked before use, retaining all current members',async t => {
  for (const reason of ['deputy','owner','expiration','member','remove','revoke','close']) {
    const {post,house,owner,deputy,other,status,appoint,hash,begin,request,approve,finish}=await recoveryFixture(t)
    await appoint()
    await begin()
    await request()
    const s=await approve()
    const {grant}=await request()
    if (reason==='expiration') {
      const h=house(owner)
      const current=h.storage.get('house')
      current.recovery.end=Date.now()-1
      h.storage.put('house',current)
      await request(403)
      await h.alarm()
    } else if (reason==='member') {
      await post('leave',other)
    } else if (reason==='remove') {
      await post('rotate',owner,{remove:deputy.member,revision:s.revision,boxes:{[owner.member]:b64(112),[other.member]:b64(112)}})
    } else if (reason==='close') {
      await post('close',owner)
      await request(410)
      await finish(grant,410)
      continue
    } else if (reason==='revoke') {
      await appoint(null)
    } else await post('cancelRecovery',reason==='deputy'?deputy:owner,{hash})
    await request(403)
    await finish(grant,403)
    assert.equal((await status(owner)).recovery,null)
  }
})
