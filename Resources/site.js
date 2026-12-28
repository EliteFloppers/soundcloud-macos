// The host injects this inside a main-frame, origin-checked closure.
const post = type => window.ipc.postMessage(JSON.stringify({ type }));
function installTheme() {
  if (!document.documentElement || document.getElementById('scd-theme')) return;
  const style = document.createElement('style');
  style.id = 'scd-theme';
  style.textContent = theme;
  (document.head || document.documentElement).appendChild(style);
}
const root = new MutationObserver(() => {
  if (document.documentElement) { installTheme(); root.disconnect(); }
});
if (!document.documentElement) root.observe(document, { childList: true });
else installTheme();

function dark() {
  if (document.body.classList.contains('theme-light')) document.body.classList.remove('theme-light');
  if (!document.body.classList.contains('theme-dark')) document.body.classList.add('theme-dark');
}
function ready() {
  installTheme();
  dark();
  new MutationObserver(dark).observe(document.body, { attributes: true, attributeFilter: ['class'] });
  post('ready');
}
if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready, { once: true });
else ready();

for (const method of ['pushState', 'replaceState']) {
  const original = history[method];
  history[method] = function (...args) {
    const result = original.apply(this, args);
    post('location');
    return result;
  };
}
window.addEventListener('popstate', () => post('location'));
window.addEventListener('hashchange', () => post('location'));
document.addEventListener('pointerdown', () => post('click'), true);

// WKWebView's navigation callback also runs for embedded frames. Route
// deliberate external link clicks through the separate popup handler.
if (/Mac/.test(navigator.platform)) {
  document.addEventListener('click', event => {
    const link = event.target.closest?.('a[href]');
    if (!event.isTrusted || !(link instanceof HTMLAnchorElement) || link.hasAttribute('download')) return;
    if (!/^https?:$/.test(link.protocol) || /(^|\.)(soundcloud\.com|facebook\.com|accounts\.google\.com|appleid\.apple\.com|account\.apple\.com)$/i.test(link.hostname)) return;
    link.target = '_blank';
    link.relList.add('noopener');
  }, true);
}
