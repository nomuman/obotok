import assert from 'node:assert/strict'
import test from 'node:test'
import { randomUUID, randomBytes } from 'node:crypto'
import { DAY, MONTHLY, YEARLY, allowInvite, budgetStep, bytes, entitled, expires, reconcile, settlement, validTransaction } from './rules.mjs'
import { notice, purchase } from './apple.mjs'

const now = Date.UTC(2026,11,28)
const tx = {
  transactionId: '1234', originalTransactionId: '1234', environment: 'Production',
  type: 'Auto-Renewable Subscription', inAppOwnershipType: 'PURCHASED',
  productId: MONTHLY, bundleId: 'jp.nomuman.obotok', appAccountToken: randomUUID(),
  purchaseDate: now, signedDate: now, expiresDate: now + 31 * DAY
}

test('new group, sixth member, renewal and 90 day access boundaries', () => {
  const h = {until:0,created:now,members:[{}],epoch:1}
  assert.equal(entitled(h, now), false)
  assert.equal(allowInvite(h, now), true)
  assert.equal(allowInvite({...h,epoch:1023},now),true)
  assert.equal(allowInvite({...h,epoch:1024},now),false)
  assert.equal(allowInvite({...h,epoch:1023,members:[{},{}]},now),false)
  assert.equal(expires(h),now + 7 * DAY)
  assert.equal(allowInvite(h, expires(h)), false)
  h.until = now + DAY
  assert.equal(entitled(h,h.until - 1),true)
  assert.equal(entitled(h,h.until),false)
  assert.equal(allowInvite(h,h.until),false)
  assert.equal(expires(h),h.until + 90 * DAY)
  h.members = Array(6).fill({})
  assert.equal(allowInvite(h,now),false)
  h.closed = true
  assert.equal(entitled(h,now),false)
})

test('strict subscription claims reject wrong products, account tokens, times and environments', () => {
  assert.equal(validTransaction(tx,'Production',now),true)
  assert.equal(validTransaction({...tx,productId:YEARLY},'Production',now),true)
  for (const changes of [
    {environment:'Xcode'}, {productId:'jp.nomuman.obotok.plus'}, {environment:'Sandbox'},
    {bundleId:'unrelated.app'}, {appAccountToken:null}, {inAppOwnershipType:'FAMILY_SHARED'},
    {signedDate:now + DAY}, {expiresDate:now + 401 * DAY},{expiresDate:now}, {type:'Non-Consumable'}
  ]) assert.equal(validTransaction({...tx,...changes},'Production',now),false)
})

test('an unsigned body, Apple test environment or unknown trust root cannot grant a plan', async () => {
  const mock = [{alg:'ES256',x5c:['','','AA==']},tx].map(x => Buffer.from(JSON.stringify(x)).toString('base64url')).join('.') + '.invalid'
  for (const realm of ['Production','Sandbox','Xcode']) {
    await assert.rejects(purchase(mock,realm))
    await assert.rejects(notice(mock,realm))
    await assert.rejects(purchase(JSON.stringify(tx),realm))
  }
})

test('a stale purchase cannot undo a refund or replace a later renewal', () => {
  const original = settlement(tx)
  const refund = settlement({...tx,signedDate:now+2000,revocationDate:now+1000},'REFUND')
  const reissued = settlement({...tx,signedDate:now+5000})
  const reversal = settlement({...tx,signedDate:now+6000},'REFUND_REVERSED')
  assert.equal(reconcile(original,refund),refund)
  assert.equal(reconcile(refund,original),refund)
  assert.equal(reconcile(refund,reissued),refund)
  assert.equal(reconcile(refund,reversal),reversal)
  const renewal = settlement({...tx,transactionId:'5678',purchaseDate:now+DAY,signedDate:now+DAY})
  assert.equal(reconcile(refund,renewal),renewal)
  assert.equal(reconcile(renewal,refund),renewal)
})

test('reserve room before checkout, cap combined storage and retain paid slots through expiry', () => {
  let record
  for (let i=0;i<60;i++) {
    record=budgetStep(record,{slot:'Production/'+i,action:i===59?'hold':'confirm'},now)
    assert.ok(record)
  }
  const extra = {slot:'Production/extra',action:'hold'}
  assert.equal(budgetStep(record,extra,now),null)
  record=budgetStep(record,extra,now+900_000)
  assert.ok(record)
  assert.equal(record.holds['Production/59'],undefined)
  const slot = 'Production/extra'
  assert.equal(budgetStep(record,{slot,action:'write'},now+900_000),null)
  record=budgetStep(record,{slot,action:'confirm'},now+900_000)
  assert.equal(budgetStep(record,{slot:'Production/full',action:'hold'},now+366*DAY),null)
  record=budgetStep(record,{slot,action:'release'},now+366*DAY)
  assert.ok(budgetStep(record,{slot:'Production/new',action:'hold'},now+366*DAY))
})

test('both copies count and rolling limits cannot be reset at a calendar boundary', () => {
  const slot='Sandbox/one'
  let record=budgetStep(null,{slot,action:'confirm'},now)
  record=budgetStep(record,{slot,action:'write'},now)
  const today=now/DAY
  assert.equal(record.days[today].writes,2)
  record.days[today]={writes:899_998,reads:7_999_999}
  record=budgetStep(record,{slot,action:'read'},now+4*DAY)
  record=budgetStep(record,{slot,action:'write'},now+4*DAY)
  for (const action of ['read','write']) {
    assert.equal(budgetStep(record,{slot,action},now+32*DAY),null)
    assert.ok(budgetStep(record,{slot,action},now+33*DAY))
  }
  for (let i=1;i<4;i++) record=budgetStep(record,{slot:'Sandbox/'+i,action:'confirm'},now)
  assert.equal(budgetStep(record,{slot:'Sandbox/overflow',action:'hold'},now),null)
  assert.ok(budgetStep(record,{slot:'Production/next',action:'hold'},now))
})

test('binary fields must have a single bounded representation', () => {
  const id = randomBytes(32)
  const text = id.toString('base64')
  assert.deepEqual(bytes(text,32),id)
  for (const value of [undefined,{},null,'',text+' ',text.slice(0,-1),randomBytes(33).toString('base64')])
    assert.equal(bytes(value,32),null)
})
