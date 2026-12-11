# Native iPhone gateway sign-in

The iPhone app offers a preset for each host. Select **MacBook** to connect to
`https://splash.junzerg.cn/hosts/mac` and enter that host's Splash token. Hosts
with pending mobile deployments appear as unavailable. The app uses
the system browser to sign in to Tinyauth on the gateway origin. Each project
read checks both the Tinyauth session and the Splash host token.

## Gateway configuration

Run [mobile-auth.mjs](mobile-auth.mjs) as a dedicated service on the gateway
using Node.js 22 or later. It binds to `127.0.0.1:4790`. Configure the bound
host prefixes explicitly.

```sh
SPLASH_MOBILE_ORIGIN=https://splash.junzerg.cn \
SPLASH_MOBILE_TINYAUTH=http://127.0.0.1:3000 \
SPLASH_MOBILE_HOSTS='{"/hosts/mac":"http://127.0.0.1:4782","/hosts/nuc":"http://127.0.0.1:4781"}' \
node mobile-auth.mjs
```

The [Nginx example](nginx-splash.junzerg.cn.conf.example) routes the four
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
| `DELETE /session` with `X-Splash-Gateway-Session` | Revokes the matching native session. |

The companion stores pending codes and native sessions in memory. The native
session expires after 30 days without a successful project read, or when
Tinyauth rejects its own session. Restarting the companion revokes its
sessions. The app saves the verified host token and native session in
device-only Keychain storage under the canonical host URL. Expiry prompts
another system-browser sign-in using the saved host token, including after
an app restart. **Change Server** revokes the native session. Use **Forget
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
