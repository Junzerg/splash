import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { mobileAuth } from '../mobile-auth.mjs'
import { memoGateway } from './memos.mjs'
import { sessions } from './session.mjs'
import { webGateway } from './web.mjs'

export async function splashIdentity({ origin, issuer, lifetime, web, hosts, webRoot, memos, now }) {
  const site = options => sessions({ ...options, origin, issuer, lifetime, now })
  const browser = await site(web)
  const notes = memoGateway({ origin, browser, memos })
  const callbacks = new Map([[browser.callback, browser]])
  const identities = new Map()
  const routes = {}
  for (const [path, options] of Object.entries(hosts)) {
    const client = await site(options)
    if (callbacks.has(client.callback)) throw Error('Each host needs a separate client')
    callbacks.set(client.callback, client)
    identities.set(path + '/__mobile/v1/auth', client)
    routes[path] = options.upstream
  }
  const mobile = mobileAuth({ origin, identities, hosts: routes, now, notes })
  const forward = webGateway({ origin, browser, routes, webRoot })
  return createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('Referrer-Policy', 'no-referrer')
    try {
      const url = new URL(req.url, origin)
      if (url.origin !== origin) return res.writeHead(400).end()
      const callback = callbacks.get(url.pathname)
      if (callback) return await callback.finish(req, res)
      if (req.url === '/oidc/memos') return await notes(req, res)
      if (req.url === '/oidc/logout') return browser.logout(req, res)
      if (req.method === 'GET' && req.url === '/oidc/login') return await browser.start(res)
      if (/^\/hosts\/[^/]+\/__mobile\/v1\/auth\//.test(url.pathname)) return await mobile(req, res)
      if (req.url.split('?')[0] !== url.pathname) return res.writeHead(400).end()
      await forward(req, res, url.pathname)
    } catch {
      if (!res.headersSent) res.writeHead(503).end()
    }
  })
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const server = await splashIdentity(JSON.parse(readFileSync(process.argv[2], 'utf8')))
  server.listen(4792, '127.0.0.1')
}
