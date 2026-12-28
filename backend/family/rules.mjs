import { Buffer } from 'node:buffer'
import { createHash, timingSafeEqual } from 'node:crypto'

export const DAY = 86_400_000
export const MAX_BYTES = 2_000_000_000
export const MONTHLY = 'jp.nomuman.obotok.family.monthly'
export const YEARLY = 'jp.nomuman.obotok.family.yearly'
export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
export const digest = value => createHash('sha256').update(value).digest('hex')
export const equal = (a,b) => a?.length === b?.length && typeof a === 'string' && timingSafeEqual(Buffer.from(a),Buffer.from(b))
export const isID = value => typeof value === 'string' && UUID.test(value)

export function bytes(value, min, max = min) {
  if (typeof value !== 'string' || value.length > 4 * Math.ceil(max / 3)) return null
  const data = Buffer.from(value, 'base64')
  return data.length >= min && data.length <= max && data.toString('base64') === value ? data : null
}

export function entitled(house, now) {
  return house.until > now && !house.closed
}

export function expires(house) {
  return house.until ? house.until + 90 * DAY : house.created + 7 * DAY
}

export function allowInvite(house, now) {
  return !house.closed && house.members.length < 6 && house.epoch + house.members.length <= 1024 && (!house.until || entitled(house, now)) && expires(house) > now
}

export function validTransaction(tx, realm, now) {
  return !!tx && tx.environment === realm && ['Production','Sandbox'].includes(realm)
    && tx.bundleId === 'jp.nomuman.obotok' && [MONTHLY,YEARLY].includes(tx.productId)
    && tx.type === 'Auto-Renewable Subscription' && tx.inAppOwnershipType === 'PURCHASED'
    && isID(tx.appAccountToken?.toLowerCase()) && /^[0-9]{1,40}$/.test(tx.originalTransactionId)
    && /^[0-9]{1,40}$/.test(tx.transactionId)
    && [tx.purchaseDate,tx.signedDate,tx.expiresDate].every(x => Number.isSafeInteger(x) && x > 0)
    && tx.purchaseDate <= now + 300_000 && tx.signedDate <= now + 300_000
    && tx.expiresDate > tx.purchaseDate && tx.expiresDate <= tx.purchaseDate + 400 * DAY
    && (tx.revocationDate == null || Number.isSafeInteger(tx.revocationDate))
}

export function settlement(tx, notification) {
  return {
    id: digest(tx.transactionId),
    original: digest(tx.originalTransactionId),
    token: tx.appAccountToken.toLowerCase(),
    realm: tx.environment,
    purchased: tx.purchaseDate,
    signed: tx.signedDate,
    until: tx.expiresDate,
    voided: tx.revocationDate || (tx.isUpgraded || ['REFUND','REVOKE'].includes(notification) ? tx.signedDate : 0),
    reversal: notification === 'REFUND_REVERSED'
  }
}

export function reconcile(previous, incoming) {
  if (!previous) return incoming
  if (previous.purchased > incoming.purchased) return previous
  if (previous.id === incoming.id) {
    if (previous.signed > incoming.signed || (previous.voided && !incoming.voided && !incoming.reversal)) return previous
  } else if (previous.purchased === incoming.purchased && previous.signed >= incoming.signed) return previous
  return incoming
}

export function budgetStep(ledger, command, now) {
  const day = Math.floor(now / DAY)
  const record = { holds: {}, days: {} }
  for (const [key, deadline] of Object.entries(ledger?.holds || {})) {
    if (deadline === 0 || deadline > now) record.holds[key] = deadline
  }
  let reads = 0, writes = 0
  for (const [date, totals] of Object.entries(ledger?.days || {})) {
    if (Number(date) < day - 32) continue
    record.days[date] = { ...totals }
    reads += totals.reads
    writes += totals.writes
  }
  const { slot, action } = command
  if (action === 'release') {
    delete record.holds[slot]
  } else if (action === 'hold' || action === 'confirm') {
    const present = Object.hasOwn(record.holds, slot)
    if (!present && Object.keys(record.holds).length >= 60) return null
    if (!present && slot.startsWith('Sandbox/') && Object.keys(record.holds).filter(k => k.startsWith('Sandbox/')).length >= 4) return null
    if (record.holds[slot] !== 0) record.holds[slot] = action === 'hold' ? now + 900_000 : 0
  } else if (action === 'read' || action === 'write') {
    if (record.holds[slot] !== 0) return null
    const count = record.days[day] ??= { reads: 0, writes: 0 }
    if (action === 'read') {
      if (reads >= 8_000_000) return null
      count.reads++
    } else {
      if (writes + 2 > 900_000) return null
      count.writes += 2
    }
  } else return null
  return record
}
