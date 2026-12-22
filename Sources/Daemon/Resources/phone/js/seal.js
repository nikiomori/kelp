// How a call to the Mac is sealed, for a paired phone (api.js) and for a reader of a shared chat (chat.js).
const text = new TextEncoder(), plain = new TextDecoder();
export function encode(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 8192) out += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(out).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
export const decode = value => Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));

export async function seal(key, about, value) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: text.encode(about) }, key, text.encode(JSON.stringify(value)));
  const box = new Uint8Array(12 + sealed.byteLength);
  box.set(iv);
  box.set(new Uint8Array(sealed), 12);
  return encode(box);
}
export async function unseal(key, about, box) {
  const bytes = decode(box);
  return JSON.parse(plain.decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.subarray(0, 12), additionalData: text.encode(about) }, key, bytes.subarray(12))));
}

export const importKey = bytes => crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);

let last = 0;
/** A number no earlier request of this phone had: the time, and 12 bits against two in one millisecond. */
// Limit: past 2^53 in September 2039, when the Mac's Number.isSafeInteger refuses every call; then count from a
// later epoch, with each device's newest number moved over by the Mac.
export const stamp = () => last = Math.max(last + 1, Date.now() * 4096 + crypto.getRandomValues(new Uint16Array(1))[0] % 4096);
