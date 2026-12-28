import { Buffer } from 'node:buffer'
import { digest, settlement, validTransaction } from './rules.mjs'

const appleG3 = '63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179'

async function verifier(jws, realm) {
  if (!['Production','Sandbox'].includes(realm) || typeof jws !== 'string' || jws.length > 60_000) throw Error()
  const parts = jws.split('.')
  if (parts.length !== 3 || !parts.every(p => /^[a-zA-Z0-9_-]+$/.test(p))) throw Error()
  const {alg, x5c, crit} = JSON.parse(Buffer.from(parts[0],'base64url'))
  if (alg !== 'ES256' || crit || !Array.isArray(x5c) || x5c.length !== 3) throw Error()
  const root = Buffer.from(x5c[2], 'base64')
  if (digest(root) !== appleG3) throw Error()
  const {SignedDataVerifier} = await import('@apple/app-store-server-library/dist/jws_verification.js')
  return new SignedDataVerifier([root], false, realm, 'jp.nomuman.obotok', 6852422807)
}

export async function purchase(jws, realm, notification) {
  const apple = await verifier(jws, realm)
  const tx = await apple.verifyAndDecodeTransaction(jws)
  if (notification && tx.productId === 'jp.nomuman.obotok.plus') return null
  if (!validTransaction(tx, realm, Date.now())) throw Error()
  return settlement(tx, notification)
}

export async function notice(jws, realm) {
  const apple = await verifier(jws, realm)
  const decoded = await apple.verifyAndDecodeNotification(jws)
  if (!decoded.data?.signedTransactionInfo) return null
  return purchase(decoded.data.signedTransactionInfo, realm, decoded.notificationType)
}
