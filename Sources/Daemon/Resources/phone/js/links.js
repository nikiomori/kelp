/** What was pasted or typed as a web page's address, or null when it is none: `example.com/a` is https. */
export function webLink(text) {
  const words = String(text ?? '').trim();
  if (!words || /\s/.test(words)) return null;
  const typed = /^[a-z][a-z0-9+.-]*:(?!\d)/i.test(words) ? words : 'https://' + words;
  let url;
  try { url = new URL(typed); } catch { return null; }
  const known = typed === words || /\.[^.\d]/.test(url.hostname) || url.hostname === 'localhost';   // a word alone is none
  return known && url.hostname && /^https?:$/.test(url.protocol) ? url.href : null;
}
