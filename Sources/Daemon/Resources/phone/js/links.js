/** A server on this Mac, or on any machine by its number: plain http, as on the Mac. */
const plain = /^(localhost|\d{1,3}(\.\d{1,3}){3})(:\d+)?([/?#]|$)/i;

/** What was pasted or typed as a web page's address, or null when it is none: `example.com/a` is https. */
export function webLink(text) {
  const words = String(text ?? '').trim();
  if (!words || /\s/.test(words)) return null;
  const typed = /^[a-z][a-z0-9+.-]*:(?!\d)/i.test(words) ? words
    : (plain.test(words) ? 'http://' : 'https://') + words;
  let url;
  try { url = new URL(typed); } catch { return null; }
  const known = typed === words || plain.test(words) || /\.[^.\d]/.test(url.hostname);   // a word alone is none
  return known && url.hostname && /^https?:$/.test(url.protocol) ? url.href : null;
}
