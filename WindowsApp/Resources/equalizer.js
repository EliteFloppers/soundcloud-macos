// Windows audio processing. Installed before the site's scripts.
(() => {
  'use strict';
  if (window.top !== window || !['soundcloud.com', 'www.soundcloud.com', 'm.soundcloud.com'].includes(location.hostname)
      || window.__scdEqualizer) return;
  const frequencies = [60, 150, 400, 1000, 2400, 15000];
  const AudioContextType = window.AudioContext || window.webkitAudioContext;
  let settings = { enabled: false, gains: frequencies.map(() => 0) };
  try { settings = normalize(JSON.parse(localStorage.getItem('scd.equalizer'))); } catch (_) {}
  const graphs = new Map();
  const sources = new WeakMap();
  const pending = new WeakSet();
  const watched = new WeakSet();
  let media = null;
  let fallbackContext = null;
  let status = 'ready';
  const post = () => {
    try { window.chrome.webview.postMessage({ type: 'equalizer', status, enabled: settings.enabled }); } catch (_) {}
  };
  function normalize(value) {
    return {
      enabled: value?.enabled === true,
      gains: frequencies.map((_, i) => Math.max(-12, Math.min(12, Number(value?.gains?.[i]) || 0)))
    };
  }
  if (!AudioContextType || !window.AudioNode) {
    window.__scdEqualizer = { configure() { status = 'unsupported'; post(); } };
    return;
  }
  const connect = AudioNode.prototype.connect;
  const disconnect = AudioNode.prototype.disconnect;
  function update(graph) {
    const now = graph.context.currentTime;
    graph.filters.forEach((filter, i) => {
      filter.gain.cancelScheduledValues(now);
      filter.gain.setTargetAtTime(settings.enabled ? settings.gains[i] : 0, now, 0.025);
    });
    // Reserve headroom for boosted bands; bypass is unity gain.
    const headroom = settings.enabled ? Math.max(0, ...settings.gains) : 0;
    graph.output.gain.cancelScheduledValues(now);
    graph.output.gain.setTargetAtTime(Math.pow(10, -headroom / 20), now, 0.025);
  }
  function graphFor(context) {
    if (graphs.has(context)) return graphs.get(context);
    const input = context.createGain();
    const filters = frequencies.map((frequency, i) => {
      const filter = context.createBiquadFilter();
      filter.type = i === 0 ? 'lowshelf' : i === frequencies.length - 1 ? 'highshelf' : 'peaking';
      filter.frequency.value = Math.min(frequency, context.sampleRate * 0.45);
      filter.Q.value = 0.8;
      return filter;
    });
    const output = context.createGain();
    const nodes = [input, ...filters, output, context.destination];
    for (let i = 0; i < nodes.length - 1; i++) connect.call(nodes[i], nodes[i + 1]);
    const graph = { context, input, filters, output };
    graphs.set(context, graph);
    update(graph);
    status = 'active';
    post();
    return graph;
  }
  // If SoundCloud uses its own Web Audio graph, insert the EQ only at its output.
  AudioNode.prototype.connect = function (destination, ...args) {
    if (destination === this.context.destination && this.context instanceof AudioContextType) {
      connect.call(this, graphFor(this.context).input, ...args);
      return destination;
    }
    return connect.call(this, destination, ...args);
  };
  AudioNode.prototype.disconnect = function (...args) {
    const graph = graphs.get(this.context);
    if (graph && args[0] === this.context.destination) args[0] = graph.input;
    return disconnect.apply(this, args);
  };
  async function attach(element) {
    if (!settings.enabled || sources.has(element) || pending.has(element)) return;
    const url = element.currentSrc || element.src;
    if (!url) return;
    // A non-CORS media source would become silent when routed into Web Audio.
    // Leave that element on its original output rather than capturing it.
    if (!element.crossOrigin && !url.startsWith('blob:') && !url.startsWith('data:')
        && new URL(url, location.href).origin !== location.origin) {
      status = 'restricted'; post(); return;
    }
    pending.add(element);
    try {
      fallbackContext ||= new AudioContextType();
      await fallbackContext.resume();
      if (fallbackContext.state !== 'running') { status = 'waiting'; post(); return; }
      const source = fallbackContext.createMediaElementSource(element);
      connect.call(source, graphFor(fallbackContext).input);
      sources.set(element, source);
      status = 'active'; post();
    } catch (_) {
      // An element already owned by the site's graph is processed by the output hook.
      status = graphs.size ? 'active' : 'waiting'; post();
    } finally { pending.delete(element); }
  }
  function watch(element) {
    media = element;
    if (!watched.has(element)) {
      watched.add(element);
      element.addEventListener('loadedmetadata', () => attach(element));
      element.addEventListener('playing', () => attach(element));
    }
    attach(element);
  }
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function (...args) { watch(this); return play.apply(this, args); };
  document.addEventListener('pointerdown', () => {
    for (const context of graphs.keys()) context.resume().catch(() => {});
    if (media) attach(media);
  }, { capture: true, passive: true });
  window.__scdEqualizer = Object.freeze({
    configure(value) {
      settings = normalize(value);
      try { localStorage.setItem('scd.equalizer', JSON.stringify(settings)); } catch (_) {}
      for (const graph of graphs.values()) update(graph);
      if (media) attach(media);
      post();
      return settings;
    }
  });
})();
