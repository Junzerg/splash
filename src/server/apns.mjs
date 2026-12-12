// Embedded by splash-server. Only the server owns the APNs signing key.
import { createPrivateKey, sign } from "node:crypto";
import { readFileSync } from "node:fs";
import { connect } from "node:http2";
import { createInterface } from "node:readline";

const encode = value => Buffer.from(JSON.stringify(value)).toString("base64url");

export function authorization(team, kid, key, now) {
  const message = encode({ alg: "ES256", kid }) + "." + encode({ iss: team, iat: now });
  const signature = sign("sha256", Buffer.from(message), { key, dsaEncoding: "ieee-p1363" });
  return message + "." + signature.toString("base64url");
}

export function payload({ host, project, session, kind }) {
  const body = kind === "done" ? "A task finished." :
    kind === "permission" ? "An agent needs your permission." : "An agent has a question.";
  return JSON.stringify({ aps: { alert: { title: "Splash", body }, sound: "default" }, host, project, session, kind });
}

export async function run() {
  const { SPLASH_APNS_TEAM: team, SPLASH_APNS_KEY_ID: kid, SPLASH_APNS_TOPIC: topic,
    SPLASH_APNS_KEY: path, SPLASH_APNS_ENV: environment } = process.env;
  const key = createPrivateKey(readFileSync(path));
  const endpoint = environment === "production" ? "https://api.push.apple.com" : "https://api.sandbox.push.apple.com";
  let jwt, issued = 0, client;
  for await (const line of createInterface({ input: process.stdin })) {
    const event = JSON.parse(line);
    const now = Math.floor(Date.now() / 1000);
    if (now - issued > 3000) {
      jwt = authorization(team, kid, key, now);
      issued = now;
    }
    if (!client || client.closed || client.destroyed) {
      client = connect(endpoint);
      client.on("error", () => console.error("Splash APNs connection failed"));
    }
    try {
      await new Promise((resolve, reject) => {
        const req = client.request({
          ":method": "POST", ":path": "/3/device/" + event.token,
          authorization: "bearer " + jwt, "apns-topic": topic,
          "apns-push-type": "alert", "apns-expiration": String(now + 600),
        });
        req.setTimeout(15000, () => req.destroy(new Error("Timeout")));
        req.on("error", reject);
        req.on("response", headers => {
          const status = headers[":status"];
          if (status !== 200) console.error("Splash APNs rejected notification", status);
        });
        req.on("close", resolve);
        req.resume();
        req.end(payload(event));
      });
    } catch { console.error("Splash APNs delivery failed"); }
  }
  client?.close();
}
