// node:zlib over fflate (already in the web app's dependencies).
import { gzipSync as gz, gunzipSync as gunz, inflateSync, deflateSync, inflateSync as inflateRaw, deflateSync as deflateRaw } from 'fflate';
import { Buffer } from 'buffer';
const u8 = (b) => (b instanceof Uint8Array ? b : new Uint8Array(b));
export const gzipSync = (b, o = {}) => Buffer.from(gz(u8(b), { level: o.level ?? 6 }));
export const gunzipSync = (b) => Buffer.from(gunz(u8(b)));
export const inflateRawSync = (b) => Buffer.from(inflateRaw(u8(b)));
export const deflateRawSync = (b, o = {}) => Buffer.from(deflateRaw(u8(b), { level: o.level ?? 6 }));
export const brotliCompressSync = (b) => Buffer.from(u8(b));
export const constants = {};
export default { gzipSync, gunzipSync, inflateRawSync, deflateRawSync, brotliCompressSync, constants, inflateSync, deflateSync };
