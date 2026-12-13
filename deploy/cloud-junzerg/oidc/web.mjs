import { request } from 'node:http'
import { pipeline } from 'node:stream'
import send from 'send'

const assets = new Set(['/index.html', '/shell.css', '/shell.js', '/hosts.json',
  '/download/index.html', '/download/Splash-Mini.dmg'])

// Only the gateway can cancel a response after the initial identity check.
export function webGateway({ origin, browser, routes, webRoot }) {
  const host = new URL(origin).host
  return async (req, res, path) => {
    const prefix = path.match(/^\/hosts\/[a-z0-9-]+(?=\/)/)?.[0]
    const file = path === '/' || path === '/download/' ? path + 'index.html' : path
    if (prefix ? !Object.hasOwn(routes, prefix) : !webRoot || !assets.has(file)) return res.writeHead(404).end()
    if (!['GET', 'HEAD'].includes(req.method) && !(prefix && req.method === 'POST')) return res.writeHead(405).end()
    const id = browser.read(req)
    const status = await browser.verify(id)
    if (res.destroyed) return
    if (status === 401 && req.method === 'GET' && req.headers['sec-fetch-mode'] === 'navigate' &&
        req.headers['sec-fetch-dest'] === 'document') return res.writeHead(302, { Location: '/oidc/login' }).end()
    if (status !== 204) return res.writeHead(status).end()

    let upstream
    function stop(code) {
      upstream?.destroy()
      if (res.destroyed || res.writableEnded) return
      if (res.headersSent) res.destroy()
      else res.writeHead(code).end()
    }
    const release = browser.track(id, prefix, () => stop(401))
    if (!release) return res.writeHead(401).end()
    res.once('close', () => {
      release()
      upstream?.destroy()
    })
    if (!prefix) {
      if (file.endsWith('.dmg')) res.setHeader('Content-Disposition', 'attachment; filename="Splash-Mini.dmg"')
      return send(req, file, { root: webRoot, index: false, cacheControl: false })
        .on('error', err => stop(err.statusCode || 500)).pipe(res)
    }

    // Keep the public origin and the selected host cookie. Never relay the Web
    // session, arbitrary forwarding headers, mobile tokens or a browser Bearer.
    const headers = { host, 'x-forwarded-proto': 'https' }
    for (const name of ['content-type', 'content-length', 'origin', 'sec-fetch-site', 'range',
      'x-elyra-token', 'x-elyra-client-id', 'x-elyra-request-id']) {
      if (req.headers[name] !== undefined) headers[name] = req.headers[name]
    }
    const selected = req.headers['x-splash-host-cookie']
    if (selected) headers.cookie = selected
    upstream = request(routes[prefix], { method: req.method, path: req.url, headers }, source => {
      if (res.destroyed || res.writableEnded) return source.destroy()
      if (path === prefix + '/logout' && req.method === 'POST' && source.statusCode === 204) {
        release()
        browser.closeHost(id, prefix)
      }
      for (const name of ['content-type', 'content-length', 'content-disposition', 'content-security-policy',
        'x-content-type-options', 'set-cookie', 'location', 'retry-after', 'accept-ranges', 'content-range',
        'x-elyra-status', 'x-elyra-error-kind']) {
        if (source.headers[name] !== undefined) res.setHeader(name, source.headers[name])
      }
      res.writeHead(source.statusCode)
      pipeline(source, res, err => { if (err) stop(502) })
    })
    upstream.on('error', () => stop(502))
    req.pipe(upstream)
  }
}
