import { strict as assert } from 'node:assert'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { finalizeEvent, generateSecretKey, getPublicKey, nip44, verifyEvent } from 'nostr-tools'
const root = process.env.UMBREL_TEST_DIR
const { chromium } = await import(pathToFileURL(root + '/node_modules/playwright-core/index.mjs'))
const browser = await chromium.launch({
  executablePath:process.env.CHROME_BIN,
  args:['--ignore-certificate-errors-spki-list='+process.env.UMBREL_TEST_SPKI],
})
const url = 'https://127.0.0.1:23080'
const [name,value] = readFileSync(root+'/umbreld-cookie','utf8').trim().split('=')
const relay = 'wss://isolated-relay.invalid/'
const signerKey = generateSecretKey()
const signerPubkey = getPublicKey(signerKey)
const methods = new Set()
const subscriptions = new Map()
try {
  const context = await browser.newContext()
  await context.addCookies([{name, value, url, secure:true, httpOnly:true, sameSite:'Lax'}])
  const page = await context.newPage()
  await page.routeWebSocket('wss://isolated-relay.invalid/**', ws => {
    const active = new Map()
    subscriptions.set(ws, active)
    ws.onClose(()=>subscriptions.delete(ws))
    ws.onMessage(raw => {
      const [type, arg, ...filters] = JSON.parse(String(raw))
      if (type==='REQ') {
        active.set(arg, filters)
        ws.send(JSON.stringify(['EOSE',arg]))
      } else if (type==='CLOSE') {
        active.delete(arg)
      } else if (type==='EVENT') {
        const request=arg
        assert.ok(verifyEvent(request))
        ws.send(JSON.stringify(['OK',request.id,true,'']))
        const conversationKey=nip44.v2.utils.getConversationKey(signerKey, request.pubkey)
        const {id,method,params}=JSON.parse(nip44.v2.decrypt(request.content,conversationKey))
        methods.add(method)
        const result = {
          connect: ()=>'ack',
          ping: ()=>'pong',
          get_public_key: ()=>signerPubkey,
          get_relays: ()=>'{}',
          sign_event: ()=>JSON.stringify(finalizeEvent(JSON.parse(params[0]),signerKey)),
        }[method]?.()
        const response=finalizeEvent({
          kind:24133,created_at:Math.floor(Date.now()/1000),tags:[['p',request.pubkey]],
          content:nip44.v2.encrypt(JSON.stringify({id,result,error:result ? undefined : 'unsupported fixture method'}),conversationKey),
        },signerKey)
        for (const [socket, requests] of subscriptions) {
          for (const [subscriptionId, filters] of requests) {
            if (filters.some(f=>!f['#p'] || f['#p'].includes(request.pubkey))) {
              socket.send(JSON.stringify(['EVENT',subscriptionId,response]))
            }
          }
        }
      }
    })
  })
  await page.goto(url + '/login', { waitUntil: 'domcontentloaded' })
  assert.equal(await page.evaluate(() => window.isSecureContext), true)
  await page.getByRole('button',{name:'Remote Signer'}).click({timeout:25000})
  const bunker = 'bunker://'+signerPubkey+'?relay='+encodeURIComponent(relay)
  await page.getByRole('textbox',{name:'Bunker input',exact:true}).fill(bunker,{timeout:15000})
  await page.getByRole('button',{name:'Connect',exact:true}).click()
  await page.waitForURL(/\/dashboard/, {timeout:45000})
  const session=(await context.cookies(url)).find(cookie=>cookie.name==='__session')
  assert.ok(session?.secure && session.httpOnly)
  assert.ok(methods.has('connect') && methods.has('get_public_key') && methods.has('sign_event'))
  console.log('Chrome verified NIP-46 remote sign-in over the isolated encrypted signer fixture on Umbrel 2.1.1.')
} finally {
  console.log('Remote fixture methods:', [...methods].join(', '))
  await browser.close()
}
