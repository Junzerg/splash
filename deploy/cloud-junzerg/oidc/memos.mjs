import { readFileSync } from 'node:fs'

const memoName = /^memos\/[a-zA-Z0-9_-]{1,128}$/
const limit = 512 * 1024

// Narrow adapter for Memos 0.24. The upstream address and identity never
// come from the browser. Don't forward upstream cookies, HTML or diagnostics.
export function memoGateway({ origin, browser, memos }, request = fetch) {
  const token = memos && readFileSync(memos.tokenFile, 'utf8').trim()
  // Serialize conflicting writers within this gateway. Native Memos writes
  // can still race the preflight read (0.24 has no conditional PATCH).
  const writing = new Set()
  return async (req, res, mobile) => {
    const end = status => res.writeHead(status).end()
    if (req.method !== 'POST') return end(405)
    if (req.headers.origin !== origin || req.headers['content-type'] !== 'application/json') return end(403)
    const identity = mobile ? mobile.identity : browser
    const id = mobile ? mobile.id : browser.read(req)
    const status = await identity.verify(id)
    if (res.destroyed || res.writableEnded || req.aborted) return
    if (status !== 204) return end(status)
    if (!token || !memos.subject || identity.subject(id) !== memos.subject) return end(403)

    const controller = new AbortController()
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(15000)])
    const cancel = () => {
      controller.abort()
      if (!res.destroyed && !res.writableEnded) end(401)
    }
    if (mobile?.signal.aborted) return end(401)
    const release = identity.track(id, '/oidc/memos', cancel)
    if (!release) return end(401)
    mobile?.signal.addEventListener('abort', cancel, { once: true })
    res.once('close', () => {
      mobile?.signal.removeEventListener('abort', cancel)
      controller.abort()
      release()
    })

    async function api(path, method = 'GET', data) {
      const response = await request('http://127.0.0.1:5230/api/v1/' + path, {
        method, signal, redirect: 'error',
        headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
        body: JSON.stringify(data),
      })
      if (!response.ok) {
        await response.body?.cancel()
        throw Error([401, 403].includes(response.status) ? 'token' : 'upstream')
      }
      return response.json()
    }

    let locked
    try {
      let size = 0
      const chunks = []
      for await (const chunk of req) {
        size += chunk.length
        if (size > limit) return end(413)
        chunks.push(chunk)
      }
      let input
      try { input = JSON.parse(Buffer.concat(chunks).toString()) } catch { return end(400) }
      const { action, content, id: name, previous, visibility, confirmed, search = '', cursor = '' } = input ?? {}
      if (!['list', 'create', 'edit', 'delete'].includes(action)) return end(400)
      if (typeof search !== 'string' || search.length > 256) return end(400)
      if (typeof cursor !== 'string' || cursor.length > 2048) return end(400)
      if (['edit', 'delete'].includes(action) && (typeof name !== 'string' || !memoName.test(name) ||
          typeof previous !== 'string')) return end(400)
      const modifying = action === 'edit' || action === 'delete'
      if (modifying && !['PRIVATE', 'PROTECTED', 'PUBLIC'].includes(visibility)) return end(409)
      if (action === 'edit' && visibility !== 'PRIVATE' && confirmed !== true) return end(409)
      if (['create', 'edit'].includes(action) && (typeof content !== 'string' || !content.trim())) return end(400)

      if (controller.signal.aborted) return
      if (modifying) {
        if (writing.has(name)) return end(409)
        writing.add(name)
        locked = name
      }
      const user = await api('auth/status', 'POST')
      if (!/^users\/\d+$/.test(user.name)) return end(424)
      let result = {}
      if (action === 'list') {
        const query = new URLSearchParams({ pageSize: '30', pageToken: cursor })
        const tag = /^#[^#\s]+$/u.test(search) ? search.slice(1) : ''
        if (tag) query.set('filter', 'tag in [' + JSON.stringify(tag) + ']')
        else if (search) query.set('filter', 'content.contains(' + JSON.stringify(search) + ')')
        const page = await api(user.name + '/memos?' + query)
        const items = page.memos.filter(m => m.creator === user.name && m.state === 'NORMAL' && memoName.test(m.name) &&
          (!tag || m.tags.includes(tag)))
          .map(m => ({ id: m.name, content: m.content, updated: m.updateTime, tags: m.tags, visibility: m.visibility }))
        result = { items, next: page.nextPageToken }
      } else if (action === 'create') {
        await api('memos', 'POST', { content, visibility: 'PRIVATE' })
      } else {
        const existing = await api(name)
        if (existing.creator !== user.name || existing.state !== 'NORMAL' || existing.name !== name) return end(403)
        if (existing.content !== previous || existing.visibility !== visibility) return end(409)
        if (action === 'delete') await api(name, 'DELETE')
        else if (visibility === 'PRIVATE') {
          // Keep private text private even if another client publishes the
          // memo between the read and the write.
          await api(name + '?updateMask=content,visibility', 'PATCH', { content, visibility })
        } else await api(name + '?updateMask=content', 'PATCH', { content })
      }
      if (!controller.signal.aborted) res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(result))
    } catch (error) {
      if (!res.writableEnded && !res.destroyed) end(error.message === 'token' ? 424 : 502)
    } finally {
      if (locked) writing.delete(locked)
    }
  }
}
