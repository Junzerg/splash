# iPhone push notifications

Push is optional. The server uses its own Agent transcript events and a Node HTTP/2 provider. The provider receives opaque routing IDs and a device token through a private pipe. Alerts contain no message text, filenames or agent output.

## Operator setup

Use an App ID with Push Notifications enabled and a matching provisioning profile. The Xcode target references Splash/Splash.entitlements. Use a separate topic and profile for an independently signed QA app. Confirm the signed application's aps-environment before selecting a host environment.

Install Node with HTTP/2 support on the server PATH. Set these variables in the private service environment, outside the repository.

| Variable | Value |
|---|---|
| SPLASH_APNS_ENV | sandbox for development signing or production for distribution |
| SPLASH_APNS_TOPIC | Signed app bundle identifier |
| SPLASH_APNS_TEAM | Apple team identifier |
| SPLASH_APNS_KEY_ID | Identifier for an APNs signing key |
| SPLASH_APNS_KEY | Absolute path to the protected .p8 private key |

Use the matching Rust server and mobile gateway. In Hosts open Notifications for the connected host, choose completed tasks or pending questions and approvals, save and grant system permission. Save with both switches off to unregister. Device registration is stored in the host database. Protect it like other service data. One host process uses one APNs topic and environment.

The [Apple registration guide](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns), [provider authentication guide](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) and [request format](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns) describe the platform contract.

## Offline preflight

On the Mac, run `python3 scripts/check_ios_push.py /path/to/Splash.app` with the provider variables set in the private environment. Use a signed device build containing its provisioning profile. The script reads the signed entitlements and embedded profile, checks the expiration, bundle ID, team and environment, and signs a short local sample with Node. It never sends a notification or prints a device token, key or JWT. Keep the private key on the provider host. If that host is separate, a missing local key leaves the signing check unverified. A QA build with push disabled should fail this check.

Run `python3 scripts/test_check_ios_push.py` to test the preflight using generated temporary keys. An offline pass cannot confirm that Apple accepts the supplied key ID or that the device receives a notification.

## Verification

Run `node --test e2e/tests/gateway/apns.test.mjs` for offline signing, payload and HTTP/2 checks. The worker test routes its connection to a loopback HTTP/2 server and checks that a 410 response for one device does not stop later requests. It never contacts Apple. Run `SPLASH_IOS_PUSH=1 just ios-test` to check system authorization and the cold-launch route after a simulator notification. Run `SPLASH_IOS_PUSH=1 SPLASH_IOS_ISOLATION=1 just ios-test` to repeat the notification while viewing the same session ID on a second host. The test checks the destination title and the first host’s unsent draft. Real delivery requires a provisioned device and server credentials. Verify one completed turn, one question and one approval, tapping each from a different host and from cold launch. Verify unsubscribe and token rotation. Delivery is best effort. The provider logs rejected status codes and currently has no durable retry queue.
