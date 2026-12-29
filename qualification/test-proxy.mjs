import { strict as assert } from 'node:assert'
import { readFileSync, writeFileSync } from 'node:fs'
import { finalizeEvent, generateSecretKey, getPublicKey } from 'nostr-tools'
const root = process.env.UMBREL_TEST_DIR
const endpoint = 'https://127.0.0.1:23080'
const patched = process.env.SFS_SIGNIN_GENERATION === 'patched'
const umbrella = readFileSync(root + '/umbreld-cookie', 'utf8').trim()
const headers = { origin: endpoint, cookie: umbrella }
const denied = await fetch(endpoint + '/healthcheck', {redirect: 'manual'})
assert.equal(denied.status, 302)
assert.match(denied.headers.get('location'), /^https:\/\/127\.0\.0\.1:2000\/app-auth\?/)
const allowed = await fetch(endpoint + '/healthcheck', {headers:{...headers, accept:'application/json'}, redirect:'manual'})
assert.equal(allowed.status, 200)
assert.equal((await allowed.json()).deploymentMode, 'self-hosted')
const csrf = await fetch(endpoint + '/auth/nostr/challenge', {
  method: 'POST', headers: {...headers, origin:'https://foreign.invalid'}
})
assert.equal(csrf.status, patched ? 401 : 403)
const key = generateSecretKey()
const pubkey = getPublicKey(key)
const challenge = await fetch(endpoint + '/auth/nostr/challenge', {
  method: 'POST',
  headers: {...headers, 'content-type': 'application/json'},
  body: patched ? JSON.stringify({pubkey}) : undefined,
})
assert.equal(challenge.status, 200)
const {challengeId, nonce, expiresAt} = await challenge.json()
const transaction = challenge.headers.getSetCookie().find(value=>value.startsWith('__nostr_login='))
if (patched) assert.ok(transaction)
const signedEvent = finalizeEvent({
  kind: 27235,
  created_at: Math.floor(Date.now()/1000),
  tags: [],
  content: ['SmartFlowSocial login', '', ...(patched ? ['Origin: ' + endpoint] : []),
    'Nonce: '+nonce, 'Purpose: login', 'Expires: '+expiresAt].join('\n'),
}, key)
const verification = await fetch(endpoint + '/auth/nostr/verify', {
  method: 'POST',
  headers: {...headers, 'content-type':'application/json', cookie: transaction ? umbrella + '; ' + transaction.split(';')[0] : umbrella},
  body: JSON.stringify({challengeId, signedEvent, ...(patched ? {} : {pubkey})}),
})
assert.equal(verification.status, 200)
const setCookie = verification.headers.getSetCookie().find(value=>value.startsWith('__session='))
assert.match(setCookie, /; Secure/)
assert.match(setCookie, /; HttpOnly/)
assert.match(setCookie, /; SameSite=Lax/)
writeFileSync(root + '/smartflowsocial-cookie', setCookie.split(';')[0], {mode:0o600})
console.log('Umbrel 2.1.1 HTTPS certificate, login redirect, protected app access, CSRF, Nostr challenge and secure session passed.')
