// server/auth.js for the app: the phone's owner is always signed in (the
// iPhone itself is the lock), so sessions and PINs are no-ops.
export const PIN_RE = /^\d{4,8}$/;
export const hashPin = () => null;
export const verifyPin = () => true;
export const throttled = () => 0;
export const recordFail = () => {};
export const recordSuccess = () => {};
export const pinTag = () => '';
export function sessionOwner(_req, findOwner) {
  const o = findOwner(1);
  return o ? { id: o.id, name: o.name, pinHash: o.pin_hash, stale: false } : { id: 1, name: 'Owner', stale: false };
}
export const issueSession = () => {};
export const clearSession = () => {};
export const getSession = () => ({ uid: 1 });
export const safeEqual = (a, b) => String(a) === String(b);
