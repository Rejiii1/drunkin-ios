// The bits of node:crypto the server code uses outside auth (which is shimmed
// whole): random ids and tokens.
import { Buffer } from 'buffer';
export const randomBytes = (n) => {
  const b = new Uint8Array(n);
  globalThis.crypto.getRandomValues(b);
  return Buffer.from(b);
};
export const randomUUID = () => globalThis.crypto.randomUUID();
export const timingSafeEqual = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
export default { randomBytes, randomUUID, timingSafeEqual };
