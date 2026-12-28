// Bridge between the soundcloud.com web player and the native app.
// Injected at document start into the main frame. Reads the player state
// (DOM first, then Media Session / <audio> as fallbacks) and posts it to
// Wry on both platforms (or the standalone test harness);
// exposes window.__scd for commands.
(() => {
  'use strict';
  if (window.top !== window) return;
  if (window.__scd) return;

  const q = (sel, root = document) => root.querySelector(sel);
  const post = (msg) => {
    try {
      if (window.ipc?.postMessage) window.ipc.postMessage(JSON.stringify(msg));
      else if (window.chrome && window.chrome.webview) window.chrome.webview.postMessage(msg);
      else window.webkit.messageHandlers.scd.postMessage(msg);
    } catch (_) {}
  };

  // --- Volume is applied straight to the media element (the site's own
  // volume control lives in the bar the app hides) and kept in localStorage.
  let volume = 1;
  let muted = false;
  try {
    const saved = parseFloat(localStorage.getItem('scd.volume'));
    if (saved >= 0 && saved <= 1) volume = saved;
    muted = localStorage.getItem('scd.muted') === '1';
  } catch (_) {}
  const applyVolume = (el) => {
    if (!el) return;
    if (Math.abs(el.volume - volume) > 0.001) el.volume = volume;
    if (el.muted !== muted) el.muted = muted;
  };
  const saveVolume = () => {
    try {
      localStorage.setItem('scd.volume', String(volume));
      localStorage.setItem('scd.muted', muted ? '1' : '0');
    } catch (_) {}
  };

  // --- Media elements. SoundCloud plays through <audio> that is often not
  // attached to the DOM, so we catch it on play().
  let media = null;
  const watched = new WeakSet();
  const watch = (el) => {
    media = el;
    applyVolume(el);
    if (watched.has(el)) return;
    watched.add(el);
    ['play', 'playing', 'pause', 'ended', 'seeked', 'durationchange'].forEach((ev) =>
      el.addEventListener(ev, () => schedule(), { passive: true }));
    ['playing', 'loadedmetadata'].forEach((ev) =>
      el.addEventListener(ev, () => applyVolume(el), { passive: true }));
  };
  const origPlay = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function (...args) {
    watch(this);
    return origPlay.apply(this, args);
  };

  // --- API client id: from the page's hydration data, or the latest one the
  // site itself used (it rotates), so library requests look like the site's own.
  let clientId = null;
  const origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) {
    const m = /[?&]client_id=([^&]+)/.exec(String(url));
    if (m && String(url).includes('api-v2.soundcloud.com')) clientId = decodeURIComponent(m[1]);
    return origOpen.call(this, method, url, ...rest);
  };
  const origFetch = window.fetch;
  window.fetch = function (input, ...rest) {
    const url = String(input && input.url ? input.url : input);
    const m = /[?&]client_id=([^&]+)/.exec(url);
    if (m && url.includes('api-v2.soundcloud.com')) clientId = decodeURIComponent(m[1]);
    return origFetch.call(this, input, ...rest);
  };
  const hydratedClientId = () => {
    const list = window.__sc_hydration;
    const item = Array.isArray(list) && list.find((h) => h && h.hydratable === 'apiClient');
    return item && item.data && item.data.id;
  };
  document.addEventListener('DOMContentLoaded', () => { clientId = clientId || hydratedClientId(); });
  const authToken = () => {
    const m = /(?:^|;\s*)oauth_token=([^;]+)/.exec(document.cookie);
    return m ? decodeURIComponent(m[1]) : null;
  };

  // --- Media Session: remember metadata and action handlers the site sets.
  const actions = {};
  let metadata = null;
  const ms = navigator.mediaSession;
  if (ms) {
    const origSetAction = ms.setActionHandler.bind(ms);
    ms.setActionHandler = (action, handler) => {
      actions[action] = handler;
      try { origSetAction(action, handler); } catch (_) {}
    };
    const desc = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(ms), 'metadata');
    if (desc && desc.get && desc.set) {
      Object.defineProperty(ms, 'metadata', {
        configurable: true,
        get: () => desc.get.call(ms),
        set: (v) => { metadata = v; desc.set.call(ms, v); schedule(); },
      });
    }
  }
  const callAction = (action, details = {}) => {
    const handler = actions[action];
    if (typeof handler !== 'function') return false;
    try { handler({ action, ...details }); return true; } catch (_) { return false; }
  };

  // --- Helpers
  const num = (v) => (typeof v === 'number' && isFinite(v) ? v : 0);
  const parseTime = (text) => {
    if (!text) return NaN;
    const parts = text.trim().split(':').map(Number);
    if (!parts.length || parts.some((p) => isNaN(p))) return NaN;
    return parts.reduce((acc, p) => acc * 60 + p, 0);
  };
  const backgroundURL = (el) => {
    if (!el) return null;
    const m = /url\(["']?(.*?)["']?\)/.exec(el.style.backgroundImage || '');
    return m ? m[1] : null;
  };
  const largeArtwork = (url) => url
    ? url.replace(/-t\d+x\d+\./, '-t500x500.').replace(/-(large|small|badge|tiny|mini|crop)\./, '-t500x500.')
    : null;
  const text = (el) => (el ? (el.getAttribute('title') || el.textContent || '').trim() : '');

  // --- State
  // Scoped to the bottom bar: the "Next up" queue panel inside .playControls
  // has its own like / shuffle buttons that come first in the DOM.
  const SEL = {
    like: '.playbackSoundBadge .sc-button-like',
    shuffle: '.playControls__elements button.shuffleControl',
    repeat: '.playControls__elements button.repeatControl',
  };

  function readState() {
    const titleLink = q('.playbackSoundBadge__titleLink');
    if (!titleLink && !metadata) return { hasTrack: false, volume, muted };

    const playButton = q('.playControls__play');
    const playing = playButton
      ? playButton.classList.contains('playing')
      : !!(media && !media.paused);

    let title = '';
    if (titleLink) {
      title = titleLink.getAttribute('title')
        || text(q('span[aria-hidden="true"]', titleLink))
        || text(titleLink);
    }
    const artistLink = q('.playbackSoundBadge__lightLink');
    const visible = value => /[^\s\p{Cf}]/u.test(value || '') ? value.trim() : '';
    let artist = visible(text(artistLink));
    let artwork = largeArtwork(backgroundURL(q('.playbackSoundBadge [style*="background-image"]')));
    if (metadata) {
      title = title || metadata.title || '';
      artist = artist || visible(metadata.artist);
      const art = metadata.artwork;
      if (!artwork && art && art.length) artwork = art[art.length - 1].src;
    }

    // Some uploaders use only a direction mark as their display name.
    if (!artist) {
      const profile = artistLink?.href?.match(/^https:\/\/(?:www\.)?soundcloud\.com\/([\w-]+)\/?(?:[?#]|$)/i);
      const track = titleLink?.href?.match(/^https:\/\/(?:www\.)?soundcloud\.com\/([\w-]+)\/[^/?#]+\/?(?:[?#]|$)/i);
      const handle = profile?.[1] || track?.[1];
      if (handle) artist = '@' + handle;
    }

    const wrap = q('.playbackTimeline__progressWrapper');
    let position = wrap ? parseFloat(wrap.getAttribute('aria-valuenow')) : NaN;
    let duration = wrap ? parseFloat(wrap.getAttribute('aria-valuemax')) : NaN;
    const shownPosition = parseTime(text(q('.playbackTimeline__timePassed span[aria-hidden="true"]')));
    const shownDuration = parseTime(text(q('.playbackTimeline__duration span[aria-hidden="true"]')));
    // Guard against the aria values being in milliseconds.
    if (isFinite(duration) && isFinite(shownDuration) && shownDuration > 0 && duration > shownDuration * 10) {
      position /= 1000;
      duration /= 1000;
    }
    if (!isFinite(position)) position = shownPosition;
    if (!isFinite(duration)) duration = shownDuration;
    if (!isFinite(position) && media) position = media.currentTime;
    if (!isFinite(duration) && media) duration = media.duration;

    const like = q(SEL.like);
    const shuffle = q(SEL.shuffle);
    const repeat = q(SEL.repeat);
    let repeatMode = 'none';
    if (repeat && repeat.classList.contains('m-one')) repeatMode = 'one';
    else if (repeat && repeat.classList.contains('m-all')) repeatMode = 'all';

    return {
      hasTrack: true,
      playing,
      title,
      artist,
      artwork: artwork || '',
      position: num(position),
      duration: num(duration),
      liked: !!like && (like.classList.contains('sc-button-selected') || like.getAttribute('aria-pressed') === 'true'),
      shuffle: !!shuffle && shuffle.classList.contains('m-shuffling'),
      repeat: repeatMode,
      url: titleLink ? titleLink.href : '',
      artistUrl: artistLink ? artistLink.href : '',
      queueVisible: !!q('.m-queueVisible'),
      volume,
      muted,
    };
  }

  let lastJSON = '';
  let pending = false;
  let observed = null;
  const observer = new MutationObserver(() => schedule());
  function tick() {
    pending = false;
    const bar = q('.playControls');
    if (bar && bar !== observed) {
      observer.disconnect();
      observer.observe(bar, { subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'title', 'href', 'style'] });
      observed = bar;
    }
    const state = readState();
    const json = JSON.stringify(state);
    if (json === lastJSON) return;
    lastJSON = json;
    post({ type: 'state', state });
  }
  function schedule() {
    if (pending) return;
    pending = true;
    setTimeout(tick, 60);
  }
  setInterval(tick, 1000);
  document.addEventListener('DOMContentLoaded', schedule);

  // --- Library: the signed-in user's playlists, albums and liked sets, for the
  // native sidebar. Same request and auth header the site's Library page uses;
  // only titles, links and artwork are posted to the app.
  const libraryItem = (entry) => {
    const set = entry.playlist || entry.system_playlist || entry.album || entry.station;
    if (!set || !set.permalink_url) return null;
    const type = String(entry.type || '');
    const owner = (set.user && set.user.username) || (set.made_for && set.made_for.username) || '';
    return {
      title: set.title || set.short_title || '',
      url: set.permalink_url,
      artwork: largeArtwork(set.artwork_url || set.calculated_artwork_url || '') || '',
      owner,
      trackCount: set.track_count || 0,
      kind: type.startsWith('album') || set.is_album ? 'album' : type.includes('station') ? 'station' : 'playlist',
      liked: type.endsWith('-like'),
    };
  };
  const shapesOf = (data) => ({
    keys: Object.keys(data || {}),
    items: ((data && data.collection) || []).slice(0, 8).map((entry) => ({
      type: entry.type,
      keys: Object.keys(entry),
      nested: Object.fromEntries(Object.entries(entry)
        .filter(([, v]) => v && typeof v === 'object')
        .map(([k, v]) => [k, Object.keys(v).slice(0, 50)])),
    })),
  });
  const fetchLibrary = async (withShapes) => {
    const token = authToken();
    const id = clientId || hydratedClientId();
    if (!token || !id) {
      post({ type: 'library', loggedIn: !!token, items: [] });
      return;
    }
    try {
      const url = 'https://api-v2.soundcloud.com/me/library/all?limit=200&offset=0&linked_partitioning=1'
        + '&client_id=' + encodeURIComponent(id);
      const res = await origFetch(url, { headers: { Authorization: 'OAuth ' + token, Accept: 'application/json' } });
      if (!res.ok) {
        post({ type: 'library', loggedIn: true, error: 'HTTP ' + res.status, items: [] });
        return;
      }
      const data = await res.json();
      const items = ((data && data.collection) || []).map(libraryItem).filter(Boolean);
      post({ type: 'library', loggedIn: true, items, shapes: withShapes ? shapesOf(data) : undefined });
    } catch (e) {
      post({ type: 'library', loggedIn: true, error: String(e), items: [] });
    }
  };

  // --- Commands
  const click = (el) => {
    if (!el) return false;
    el.click();
    return true;
  };
  // First play button on the page itself (the bar's own button is .sc-button-play too).
  const firstPlayable = () => {
    const buttons = [...document.querySelectorAll('.sc-button-play, .playButton')]
      .filter((b) => !b.closest('.playControls') && !b.classList.contains('disabled'));
    return buttons.find((b) => {
      const r = b.getBoundingClientRect();
      return r.width > 0 && r.height > 0;
    }) || buttons[0] || null;
  };

  const api = {
    state: () => readState(),
    toggle() {
      if (!readState().hasTrack) return click(firstPlayable());
      if (click(q('.playControls__play'))) return true;
      if (media) {
        if (media.paused) media.play(); else media.pause();
        return true;
      }
      return callAction(readState().playing ? 'pause' : 'play');
    },
    play() { return readState().playing ? true : api.toggle(); },
    pause() { return readState().playing ? api.toggle() : true; },
    next() { return click(q('.playControls__next')) || callAction('nexttrack'); },
    previous() { return click(q('.playControls__prev')) || callAction('previoustrack'); },
    like() { return click(q(SEL.like)); },
    shuffle() { return click(q(SEL.shuffle)); },
    repeat() { return click(q(SEL.repeat)); },
    toggleQueue() { return click(q('.playbackSoundBadge__showQueue')); },
    setVolume(value) {
      volume = Math.min(1, Math.max(0, Number(value) || 0));
      muted = false;
      applyVolume(media);
      saveVolume();
      schedule();
      return volume;
    },
    toggleMute() {
      muted = !muted;
      applyVolume(media);
      saveVolume();
      schedule();
      return muted;
    },
    search(query) {
      return api.navigate('/search?q=' + encodeURIComponent(query));
    },
    // Fire and forget: the result arrives as a { type: 'library' } message.
    loadLibrary(withShapes) {
      fetchLibrary(!!withShapes);
      return true;
    },
    seek(seconds) {
      if (callAction('seekto', { seekTime: seconds })) return true;
      const wrap = q('.playbackTimeline__progressWrapper');
      const { duration } = readState();
      if (wrap && duration > 0) {
        const r = wrap.getBoundingClientRect();
        if (r.width > 0) {
          const ratio = Math.min(1, Math.max(0, seconds / duration));
          const opts = {
            bubbles: true, cancelable: true, view: window, button: 0,
            clientX: r.left + r.width * ratio, clientY: r.top + r.height / 2,
          };
          wrap.dispatchEvent(new MouseEvent('mousedown', opts));
          wrap.dispatchEvent(new MouseEvent('mouseup', opts));
          return true;
        }
      }
      if (media) { media.currentTime = seconds; return true; }
      return false;
    },
    // Client-side navigation so playback keeps going.
    navigate(path) {
      const a = document.createElement('a');
      a.href = path;
      a.style.display = 'none';
      document.body.appendChild(a);
      let handled = false;
      const guard = (e) => { handled = e.defaultPrevented; e.preventDefault(); };
      window.addEventListener('click', guard, { once: true });
      a.click();
      window.removeEventListener('click', guard);
      a.remove();
      if (!handled) {
        history.pushState({}, '', a.href);
        window.dispatchEvent(new PopStateEvent('popstate', { state: {} }));
      }
      return handled;
    },
    focusSearch() {
      const input = q('input[type="search"]') || q('.headerSearch__input');
      if (!input) return false;
      input.focus();
      input.select();
      return true;
    },
    debugQuery(selector) {
      const all = document.querySelectorAll(selector);
      return JSON.stringify({
        selector,
        count: all.length,
        html: all[0] ? all[0].outerHTML.replace(/<svg[\s\S]*?<\/svg>/g, '<svg/>').slice(0, 8000) : null,
      });
    },
    debugDump() {
      const bar = q('.playControls');
      const selectors = [
        '.playControls', '.playControls__play', '.playControls__next', '.playControls__prev',
        '.playbackTimeline__progressWrapper', '.playbackTimeline__timePassed', '.playbackTimeline__duration',
        '.playbackSoundBadge__titleLink', '.playbackSoundBadge__lightLink', SEL.like, SEL.shuffle, SEL.repeat,
        '.sc-button-play', '.playButton',
        'input[type="search"]', '.headerSearch__input',
      ];
      return JSON.stringify({
        url: location.href,
        found: Object.fromEntries(selectors.map((s) => [s, document.querySelectorAll(s).length])),
        state: readState(),
        mediaSession: !!ms,
        actions: Object.keys(actions),
        media: media ? { paused: media.paused, currentTime: media.currentTime, duration: media.duration } : null,
        playControls: bar ? bar.outerHTML.slice(0, 6000) : null,
      });
    },
  };

  Object.defineProperty(window, '__scd', { value: Object.freeze(api) });
})();
