# Native iPhone gateway sign-in

Select **MacBook**, **NUC** or **Go Rich 2** and enter the selected host's
Splash token. The presets use `https://splash.junzerg.cn` with paths
`/hosts/mac`, `/hosts/nuc` and `/hosts/go-rich-2`, respectively.
Use **Custom gateway** for a different HTTPS gateway. The app uses
the system browser to sign in to Tinyauth on the gateway origin. Each project,
session, conversation, or message request checks both the Tinyauth session
and the Splash host token.

## Gateway configuration

Run [mobile-auth.mjs](mobile-auth.mjs) as a dedicated service on the gateway
using Node.js 22 or later. It binds to `127.0.0.1:4790`. Configure the bound
host prefixes explicitly.

```sh
SPLASH_MOBILE_ORIGIN=https://splash.junzerg.cn \
SPLASH_MOBILE_TINYAUTH=http://127.0.0.1:3000 \
SPLASH_MOBILE_HOSTS='{"/hosts/mac":"http://127.0.0.1:4782","/hosts/nuc":"http://127.0.0.1:4781","/hosts/go-rich-2":"http://127.0.0.1:4783"}' \
node mobile-auth.mjs
```

The [Nginx example](nginx-splash.junzerg.cn.conf.example) routes the
mobile auth endpoints to this service. Nginx is the service's trusted ingress
and sets `X-Real-IP` from its client address. The companion calls Tinyauth's
Nginx forward-auth endpoint with the configured public origin, the request
path and the trusted client address. Keep the Tinyauth app URL on the same
HTTPS origin, use secure cookies and keep both internal listeners on loopback.
The companion expects Tinyauth v5's namespaced session cookie. Tinyauth
handles the configured login factors and per-route access policy.

## App exchange

All paths below are relative to `/hosts/<name>/__mobile/v1/auth`.

| Request | Result |
| --- | --- |
| `GET /authorize?challenge=…&state=…` | Redirects to the same-origin Tinyauth login page as needed. After sign-in, redirects to `no.helgesverre.splash.ios:/gateway?code=…&state=…`. |
| `POST /exchange` with JSON `{ "code": "…", "verifier": "…" }` | Checks the SHA-256 challenge and host scope, consumes the 90-second code and returns an opaque `{ "token": "…" }`. |
| `GET /projects` with `X-Splash-Gateway-Session` and the host `Authorization: Bearer …` | Rechecks the Tinyauth session and forwards the host token to Splash's existing projects endpoint. Renews the native session after a successful project read. Returns `401` for expired gateway credentials and `403` for a rejected host token. |
| `GET /sessions?project=…` with the same headers | Checks the same gateway and host credentials and reads only unarchived session summaries for the named project. Renews the native session on success. |
| `GET /conversation?session=…&cursor=…` with the same headers | Without a cursor, returns `{cursor, replace_from: 0, conversation}`. Subsequent reads wait up to 12 seconds for the selected session. Replies preserve the confirmed prefix and replace entries from `replace_from`. A new server instance resets the prefix to zero. HTTP `204` keeps the existing transcript. |
| `GET /download` | Streams an original workspace file or a stored attachment. Requires a session ID and exactly one path or attachment ID. Host authorization and path resolution stay on the selected Splash server. |
| `POST /action` | Forwards JSON to the Rust mobile operation allowlist. This includes host folder browsing, project removal, allowlisted host preferences, project-scoped transcript search, attention acknowledgements, session lifecycle and history management, agent probes, skill and command documents, MCP server metadata, extra workspace folders, repository and branch information, launch arguments, CLI upgrades, goal controls, account quota, history, questions, permissions, queue operations, configuration, device registration, host information, session-scoped workspace change subscriptions, read-only file review, protocol metadata, GitHub and shared terminal operations. The server limits this body to 2 MiB. |
| `POST /deliver` | Sends or queues text and up to four base64 attachments. A client-generated request UUID identifies a retry. A repeated confirmed delivery returns 204. A different payload with the same UUID returns 409. An incomplete reservation remains unconfirmed. Allow 56 MiB at ingress for the encoded 40 MiB message limit. |
| `POST /cancel` with the same headers and JSON `{ "session": "…" }` | Stops the active turn and pauses queued prompts. Only offered when the conversation reports `can_cancel`. |
| `POST /prompt` with the same headers and JSON `{ "session": "…", "text": "…" }` | Sends a message or queues it while the agent is busy. Returns `204` when accepted and `409` for a rejected operation. Cold sessions can take up to 185 seconds to resume, so the gateway and ingress allow time for admission. |
| `DELETE /session` with `X-Splash-Gateway-Session` | Revokes the matching native session. |

The companion stores pending codes and native sessions in memory. The native
session expires after 30 days without a successful mobile request, or when
Tinyauth rejects its own session. Restarting the companion revokes its
sessions. The app saves the verified host token and native session in
device-only Keychain storage under the canonical host URL. Expiry prompts
another system-browser sign-in using the saved host token, including after
an app restart. Switching hosts retains saved sessions. Choose **Forget** beside a host to request revocation. Use **Forget
saved server token** on the connection screen to remove the saved host token.
A rejected host token is removed automatically.

## Isolated verification

Run the bridge protocol test with
`node --test e2e/tests/gateway/mobile-auth.test.mjs`. Run the native
system-browser flow with `SPLASH_IOS_TINYAUTH=/path/to/tinyauth just ios-test`.
The executable must run on the test Mac. Tinyauth v5.2.0 can be built for
macOS from its tagged source by building the frontend, copying its
`frontend/dist` into `internal/assets/dist` and building `./cmd/tinyauth`.
The XCTest harness starts a fresh Tinyauth instance, a local HTTPS gateway
and an isolated Splash Server with a real fixture project. The fixture login
uses password and TOTP. The generated CA is added to the disposable simulator's
trust store. Set `SPLASH_IOS_RUNTIME` to an installed runtime version such as
`26.2` when reproducing on a specific iOS build.

### Native workspace operations

The selected host advertises optional capabilities on the projects response. Clients hide unsupported operations. Terminal access grants the same shell privileges as the Web client. Each shell instance has a distinct token. Reads use a byte offset into bounded scrollback. Resizing, writing and closing require the current token and the correct session. Clients must never automatically replay uncertain input. The terminal stays open on dismissal until the session ends, the process exits or a client explicitly ends it.

The diagnostics operation exports allowlisted event metadata only. It does not return raw RPC payloads. The GitHub operations reuse the host's GitHub CLI identity and project links. Publishing an issue writes to the selected repository. No GitHub credentials are stored on the phone by these operations.

## Separate-origin OIDC candidate (local only)

The instructions above describe the legacy same-origin service. The current
iPhone client has a MacBook preset and a custom gateway field. A NUC route in
a template does not imply a deployed preset. The isolated [OIDC companion](oidc/splash.mjs)
uses a separate confidential client per host and another for Web. The app
receives only its existing one-time code and host-scoped session. The hard
OIDC deadline also limits code exchange, long reads and downloads. A new login
on the same client can invalidate the previous grant. See the [handoff](../../docs/trade-auth-handoff.md)
for test commands, pending limits, sign-out scopes and rollback.
