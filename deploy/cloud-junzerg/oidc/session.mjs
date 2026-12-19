// One instance per confidential client. No refresh tokens or cross-application store.
import { randomBytes } from 'node:crypto'
import * as oidc from 'openid-client'

const random = () => randomBytes(32).toString('base64url')
const attributes = '; Path=/; Secure; HttpOnly; SameSite=Lax'

function cookie(header, name) {
  const values = (header || '').split(';').map(v => v.trim()).filter(v => v.startsWith(name + '='))
  return values.length === 1 ? values[0].slice(name.length + 1) : ''
}

export async function sessions({ issuer, origin, clientId, clientSecret, subjects, lifetime, now = Date.now }) {
  for (const site of [issuer, origin]) {
    if (!site.startsWith('https://') || new URL(site).origin !== site) throw Error('Expected HTTPS origin')
  }
  if (issuer === origin || !/^[a-z0-9-]{1,48}$/.test(clientId) || !clientSecret ||
      !Number.isInteger(lifetime) || lifetime < 1 || lifetime > 604800 ||
      !Array.isArray(subjects) || !subjects.every(s => typeof s === 'string' && s)) throw Error('Invalid client')
  const config = await oidc.discovery(new URL(issuer), clientId, clientSecret, undefined, { timeout: 3 })
  config.timeout = 2
  oidc.enableNonRepudiationChecks(config)
  const metadata = config.serverMetadata()
  for (const endpoint of [metadata.authorization_endpoint, metadata.token_endpoint, metadata.jwks_uri, metadata.userinfo_endpoint]) {
    if (new URL(endpoint).origin !== issuer) throw Error('Unexpected endpoint')
  }
  const name = '__Host-' + clientId
  const binding = name + '-login'
  const callback = '/oidc/callback/' + clientId
  const pending = new Map()
  const active = new Map()

  // Close transports even when the client never makes another request.
  function revoke(id) {
    const record = active.get(id)
    if (!record) return
    active.delete(id)
    clearTimeout(record.timer)
    for (const cancel of record.transfers.keys()) cancel()
  }

  function track(id, host, cancel) {
    const record = active.get(id)
    if (!record || record.until <= now()) return
    record.transfers.set(cancel, host)
    return () => record.transfers.delete(cancel)
  }

  function closeHost(id, host) {
    const record = active.get(id)
    if (!record) return
    for (const [cancel, path] of record.transfers) if (path === host) cancel()
  }

  function expire() {
    for (const [key, item] of pending) if (item.until <= now()) pending.delete(key)
    for (const [id, item] of active) if (item.until <= now()) revoke(id)
  }

  async function start(res, destination = '/') {
    expire()
    if (!destination.startsWith('/') || new URL(destination, origin).origin !== origin) throw Error('Invalid destination')
    if (pending.size >= 256) return res.writeHead(429).end()
    const key = random()
    const checks = { expectedState: oidc.randomState(), expectedNonce: oidc.randomNonce(),
      pkceCodeVerifier: oidc.randomPKCECodeVerifier(), idTokenExpected: true }
    const location = oidc.buildAuthorizationUrl(config, {
      scope: 'openid', response_type: 'code', redirect_uri: origin + callback,
      state: checks.expectedState, nonce: checks.expectedNonce, code_challenge_method: 'S256',
      code_challenge: await oidc.calculatePKCECodeChallenge(checks.pkceCodeVerifier),
    })
    pending.set(key, { checks, destination, until: now() + 180000 })
    res.writeHead(303, { Location: location.href, 'Set-Cookie': binding + '=' + key + attributes + '; Max-Age=180' }).end()
  }

  async function finish(req, res) {
    expire()
    const url = new URL(req.url, origin)
    const key = cookie(req.headers.cookie, binding)
    const flow = pending.get(key)
    if (req.method !== 'GET' || url.origin !== origin || url.pathname !== callback || !flow || flow.exchanging ||
        url.searchParams.getAll('state').length !== 1 ||
        url.searchParams.get('state') !== flow.checks.expectedState) return res.writeHead(400).end()
    flow.exchanging = true
    const clear = binding + '=' + attributes + '; Max-Age=0'
    res.setHeader('Set-Cookie', clear)
    try {
      if (url.searchParams.has('error') || url.searchParams.getAll('code').length !== 1) return res.writeHead(400).end()
      const tokens = await oidc.authorizationCodeGrant(config, url, flow.checks)
      // Logout may cancel this browser's flow while the token endpoint is responding.
      if (pending.get(key) !== flow || flow.until <= now()) return res.writeHead(401).end()
      const { sub, exp } = tokens.claims()
      if (!subjects.includes(sub)) return res.writeHead(403).end()
      const until = Math.min(exp * 1000, now() + lifetime * 1000)
      if (!Number.isFinite(until) || until <= now()) return res.writeHead(401).end()
      // Verify the freshly minted grant once at sign-in; Tinyauth v5 replaces
      // the previous access token for the same subject on another device login,
      // so keeping per-device sessions local lets multiple clients stay online.
      await oidc.fetchUserInfo(config, tokens.access_token, sub)
      if (pending.get(key) !== flow || flow.until <= now() || until <= now()) return res.writeHead(401).end()
      if (active.size >= 512) return res.writeHead(429).end()
      revoke(cookie(req.headers.cookie, name))
      const id = random()
      const timer = setTimeout(() => revoke(id), until - now()).unref()
      active.set(id, { until, sub, timer, transfers: new Map() })
      res.writeHead(303, { Location: flow.destination,
        'Set-Cookie': [clear, name + '=' + id + attributes + '; Max-Age=' + lifetime] }).end()
    } catch (error) {
      const rejected = error.error === 'invalid_grant' || error.cause?.status === 401 || error.response?.status === 401
      res.writeHead(rejected ? 401 : 503).end()
    } finally {
      pending.delete(key)
    }
  }

  async function verify(id) {
    expire()
    const record = active.get(id)
    if (!record) return 401
    if (!subjects.includes(record.sub)) {
      revoke(id)
      return 403
    }
    return record.until > now() ? 204 : 401
  }

  function logout(req, res) {
    res.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'")
    res.setHeader('Content-Type', 'text/html; charset=utf-8')
    const head = '<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="same-origin">'
    if (req.method === 'GET') {
      return res.end(head + '<title>Sign out</title><h1>Sign out of this site?</h1>' +
        '<p>Your other apps and the identity service stay signed in.</p>' +
        '<form method="post"><button>Sign out</button> <a href="/">Cancel</a></form>')
    }
    if (req.method !== 'POST' || req.headers.origin !== origin) return res.writeHead(403).end()
    revoke(cookie(req.headers.cookie, name))
    pending.delete(cookie(req.headers.cookie, binding))
    res.setHeader('Set-Cookie', [name, binding].map(n => n + '=' + attributes + '; Max-Age=0'))
    if (req.headers['sec-fetch-mode'] === 'navigate') {
      return res.end(head + '<title>Signed out</title><h1>Signed out of this site</h1><a href="/">Sign in again</a>')
    }
    res.writeHead(204).end()
  }
  return { callback, start, finish, verify, logout, track, closeHost,
    subject: id => active.get(id)?.sub,
    expiresAt: id => active.get(id)?.until ?? 0, read: req => cookie(req.headers.cookie, name) }
}
