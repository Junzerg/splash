# Memos in the hosted workbench

Open **Memos** in the session side panel. **Save to Memos** copies a completed reply as a private text note. **Quote in chat** appends the note to the current prompt without submitting it. Search for a single #tag to match that exact Memos tag. Other queries search the body. Use the refresh control to see changes made in another host or on the Memos website. In the editor, add or remove inline hashtags to change tags. Saving a public or protected note requires confirmation of its audience. Deletion is permanent after confirmation.

Edits and deletions check the original content and visibility. If either changed, copy your draft, cancel, refresh and reopen the note. An older browser tab missing the visibility field must reload. The gateway rejects concurrent writes to the same note and includes private visibility in the same PATCH as private text. Memos 0.24.0 has no conditional update or delete here. A separate Memos client can still race the last check, so avoid editing the same memo simultaneously.

The UI targets Web hosts mounted under `/hosts/<name>`. Local desktop, direct servers at the root path and native iPhone views have no Memos integration. The client sends requests only to the same origin at `POST /oidc/memos`. No agent can automatically retrieve notes through a new tool. Treat quoted text as untrusted context.

## Integrated gateway

The adapter targets Memos **0.24.0** on loopback port 5230. Create a dedicated access token in the existing Memos account. Keep it in a root-only file and use systemd `LoadCredential` for the gateway process. Never put the token in the browser, a URL, the repository or a host's agent settings.

Add an optional top-level object to the private gateway configuration, substituting the allowed Web OIDC subject and the actual service credential path.

```json
{
  "memos": {
    "subject": "<one allowed web subject>",
    "tokenFile": "/run/credentials/p10-splash.service/memos.token"
  }
}
```

Ship `memos.mjs` alongside `splash.mjs`, `session.mjs` and `web.mjs`. The normal Nginx `/oidc/` route already reaches the adapter. The gateway verifies the active browser session and exact subject. It sends only the server-side access token to Memos, derives the owner from the auth status endpoint, filters list results by creator, and verifies ownership before editing or deleting. There is no general proxy. When rotating credentials, replace the source file, restart the consuming service during a maintenance window and revoke the previous token.

## Deployment on 2026-12-19

The active gateway loads the integrated adapter in the same process as Web login. Its service drop-in adds the Memos credential. The standalone service was stopped and disabled. The Nginx OIDC route forwards requests to the gateway on loopback port 4792. A different valid Web subject receives 403. The account binding is explicit even if the Web allowlist grows.

- The cloud release is under `/opt/p10/splash-memos-v2`. Preserve the service credential, the private configuration and the `mobile-auth.mjs` relative path in future rollouts. Replacing the gateway clears in-memory sessions, so plan for one sign-in per affected device.
- NUC and Go Rich 2 have verified binaries installed for the next normal service start. Running processes were left intact to preserve active agents. The MacBook build is pending in its own workbench.
- While those processes remain on their old builds, `legacy.conf` matches two complete, known HTML asset blocks (JS, preload and CSS together). The fingerprints start with `index-B0YouhBw.js` and `index-DbVvKCLv.js`. A different build passes through unchanged. This deployment-only compatibility rule is not part of the normal gateway template. Do not restore the generic index prefix replacement.
- After rollout, verify the host documents load their own assets and include the Memos tab. Remove the document filter, then remove the authenticated compatibility asset locations after old tabs drain. Check Nginx configuration and reload gracefully. No Memos-specific Nginx proxy or separate process is needed.
- The previous vhost, private gateway config and Linux binaries were backed up separately. Keep private files on their original machines. If Memos must be disabled, deny the exact API location and reload Nginx. Avoid restoring the old single-owner authentication adapter.

## Verification

Run `node --test e2e/tests/gateway/*.test.mjs` after building the headless server. The Web Playwright flow in `e2e/tests/web/memos.spec.ts` uses a synthetic API. The documentation screenshots use an isolated Memos 0.24.0 instance and a synthetic gateway identity. Verify private creation, a visibility conflict, explicit public editing and deletion in that isolated environment. Never use personal notes as fixtures.
