// Xcode's automatic signing makes a new "Apple Development" certificate on every
// CI run (the runner's keychain starts empty), and Apple caps how many can exist.
// This revokes the development certificates the API key created on earlier runs,
// so the next archive can make a fresh one. Distribution certificates are untouched.
//
// Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (path to the .p8)
import { createPrivateKey, sign } from "node:crypto";
import { readFileSync } from "node:fs";

const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH } = process.env;
const b64url = (buf) => Buffer.from(buf).toString("base64url");
const now = Math.floor(Date.now() / 1000);
const header = b64url(JSON.stringify({ alg: "ES256", kid: ASC_KEY_ID, typ: "JWT" }));
const payload = b64url(JSON.stringify({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }));
const key = createPrivateKey(readFileSync(ASC_KEY_PATH));
const signature = sign("sha256", Buffer.from(`${header}.${payload}`), { key, dsaEncoding: "ieee-p1363" });
const token = `${header}.${payload}.${b64url(signature)}`;

const api = async (path, method = "GET") => {
  const res = await fetch(`https://api.appstoreconnect.apple.com${path}`, {
    method,
    headers: { Authorization: `Bearer ${token}` },
  });
  if (!res.ok && res.status !== 204) throw new Error(`${method} ${path}: ${res.status} ${await res.text()}`);
  return res.status === 204 ? null : res.json();
};

const list = await api("/v1/certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT&limit=200");
const certs = list.data ?? [];
console.log(`Found ${certs.length} development certificate(s).`);
for (const c of certs) {
  await api(`/v1/certificates/${c.id}`, "DELETE");
  console.log(`Revoked development certificate ${c.id} (expired ${c.attributes?.expirationDate ?? "?"})`);
}
