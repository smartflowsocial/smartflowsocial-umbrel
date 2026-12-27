import { strict as assert } from 'node:assert'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { finalizeEvent, generateSecretKey, getPublicKey } from 'nostr-tools'
const root = process.env.UMBREL_TEST_DIR
const { chromium } = await import(pathToFileURL(root + '/node_modules/playwright-core/index.mjs'))
const browser = await chromium.launch({
  executablePath:process.env.CHROME_BIN,
  args:['--ignore-certificate-errors-spki-list='+process.env.UMBREL_TEST_SPKI],
})
const url = 'https://127.0.0.1:23080'
const umbrella = readFileSync(root + '/umbreld-cookie', 'utf8').trim()
const [name, value] = umbrella.split('=')
try {
  const context = await browser.newContext()
  await context.addCookies([{name, value, url, secure:true, httpOnly:true, sameSite:'Lax'}])
  const page = await context.newPage()
  const key = generateSecretKey()
  await page.exposeFunction('fixturePublicKey', () => getPublicKey(key))
  await page.exposeFunction('fixtureSignEvent', event => finalizeEvent(event, key))
  await page.addInitScript(() => {
    window.nostr = { getPublicKey: window.fixturePublicKey, signEvent: window.fixtureSignEvent }
  })
  await page.goto(url + '/login', { waitUntil: 'domcontentloaded' })
  assert.equal(await page.evaluate(() => window.isSecureContext), true)
  await page.getByRole('button', {name:'Browser Extension'}).click({timeout:25000})
  const eventual = await Promise.race([
    page.waitForURL(/\/dashboard/, {timeout:30000}).then(()=>true),
    page.getByText('Continue with extension', {exact:false}).first().waitFor({timeout:10000}).then(()=>false).catch(()=>true),
  ])
  if (!eventual) {
    await page.getByText('Continue with extension', {exact:false}).first().click()
    await page.waitForURL(/\/dashboard/, {timeout:30000})
  }
  assert.match(page.url(), /\/dashboard/)
  const session = (await context.cookies(url)).find(cookie => cookie.name==='__session')
  assert.ok(session?.secure && session.httpOnly && session.sameSite==='Lax')
  console.log('Chrome verified secure context and signed in through the NIP-07 browser API fixture on Umbrel 2.1.1.')
} finally {
  await browser.close()
}
