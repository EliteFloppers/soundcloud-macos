// Web Audio processing in the site's renderer, before the site's scripts.
(() => {
  'use strict';
  if (window.top !== window || !['soundcloud.com', 'www.soundcloud.com', 'm.soundcloud.com'].includes(location.hostname)
      || window.__scdEqualizer) return;
  const frequencies = [60, 150, 400, 1000, 2400, 15000];
  const AudioContextType = window.AudioContext || window.webkitAudioContext;
  let settings = { enabled: false, gains: frequencies.map(() => 0) };
  try { settings = normalize(JSON.parse(localStorage.getItem('scd.equalizer'))); } catch (_) {}
  const graphs = new Map();
  const mediaContexts = new WeakMap();
  const watched = new WeakSet();
  let media = null;
  let fallbackContext = null;
  let resuming = false;
  let lastStatus;
  const post = status => {
    const key = status + ':' + settings.enabled;
    if (key === lastStatus) return;
    lastStatus = key;
    try {
      const message = { type: 'equalizer', status };
      if (window.ipc?.postMessage) window.ipc.postMessage(JSON.stringify(message));
      else window.chrome.webview.postMessage(message);
    } catch (_) {}
  };
  function normalize(value) {
    return {
      enabled: value?.enabled === true,
      gains: frequencies.map((_, i) => Math.max(-12, Math.min(12, Number(value?.gains?.[i]) || 0)))
    };
  }
  if (!AudioContextType || !window.AudioNode) {
    window.__scdEqualizer = { configure() { post('unsupported'); } };
    return;
  }
  const connect = AudioNode.prototype.connect;
  const disconnect = AudioNode.prototype.disconnect;
  const createMediaSource = AudioContextType.prototype.createMediaElementSource;
  // Leave ordinary signals at their original level. Smooth only boosted peaks
  // near full scale, using a scaled input to retain the curve above 1.0.
  const peakScale = 1 / 16;
  const peakCurve = Float32Array.from({ length: 4097 }, (_, i) => {
    const sample = (i / 2048 - 1) / peakScale;
    const magnitude = Math.abs(sample);
    return magnitude <= 0.9 ? sample : Math.sign(sample) * (0.9 + 0.1 * Math.tanh((magnitude - 0.9) / 0.1));
  });

  function setParameter(parameter, value, now) {
    parameter.cancelScheduledValues(now);
    parameter.setTargetAtTime(value, now, 0.015);
  }

  function update(graph) {
    const now = graph.context.currentTime;
    const processing = settings.enabled && settings.gains.some(gain => gain !== 0);
    graph.filters.forEach((filter, i) => {
      setParameter(filter.gain, settings.gains[i], now);
    });
    setParameter(graph.dry.gain, processing ? 0 : 1, now);
    setParameter(graph.wet.gain, processing ? 1 : 0, now);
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
    const dry = context.createGain();
    const wet = context.createGain();
    wet.gain.value = 0;
    const peakInput = context.createGain();
    peakInput.gain.value = peakScale;
    const peakGuard = context.createWaveShaper();
    peakGuard.curve = peakCurve;
    connect.call(input, dry);
    connect.call(dry, context.destination);
    const nodes = [input, ...filters, peakInput, peakGuard, wet, context.destination];
    for (let i = 0; i < nodes.length - 1; i++) connect.call(nodes[i], nodes[i + 1]);
    const graph = { context, input, filters, dry, wet };
    graphs.set(context, graph);
    update(graph);
    context.addEventListener('statechange', () => {
      if (context.state === 'closed') graphs.delete(context);
      refresh();
    });
    return graph;
  }
  // If SoundCloud uses its own Web Audio graph, insert the EQ only at its output.
  AudioNode.prototype.connect = function (destination, ...args) {
    if (destination === this.context.destination && this.context instanceof AudioContextType) {
      connect.call(this, graphFor(this.context).input, ...args);
      refresh();
      return destination;
    }
    return connect.call(this, destination, ...args);
  };
  AudioNode.prototype.disconnect = function (...args) {
    const graph = graphs.get(this.context);
    if (graph && args[0] === this.context.destination) args[0] = graph.input;
    return disconnect.apply(this, args);
  };
  if (createMediaSource) {
    AudioContextType.prototype.createMediaElementSource = function (element) {
      const source = createMediaSource.call(this, element);
      mediaContexts.set(element, this);
      return source;
    };
  }

  function refresh() {
    if (!settings.enabled) { post('ready'); return; }
    if (!media) {
      post([...graphs.keys()].some(context => context.state === 'running') ? 'active' : 'ready');
      return;
    }
    const owner = mediaContexts.get(media);
    if (owner) {
      post(graphs.has(owner) && owner.state === 'running' ? 'active' : 'ready');
      return;
    }
    const url = media.currentSrc;
    if (!url) { post('ready'); return; }
    // Never reroute a cross-origin element that did not opt into CORS.
    if (!media.crossOrigin && !url.startsWith('blob:') && !url.startsWith('data:')
        && new URL(url).origin !== location.origin) {
      post('restricted');
      return;
    }
    if (media.paused || media.readyState < HTMLMediaElement.HAVE_CURRENT_DATA || !createMediaSource) {
      post('ready');
      return;
    }
    try {
      fallbackContext ??= new AudioContextType();
      if (fallbackContext.state !== 'running') {
        post('waiting');
        if (!resuming) {
          resuming = true;
          fallbackContext.resume().then(() => { resuming = false; refresh(); }, () => { resuming = false; });
        }
        return;
      }
      const graph = graphFor(fallbackContext);
      const source = fallbackContext.createMediaElementSource(media);
      connect.call(source, graph.input);
      post('active');
    } catch (_) {
      post('ready');
    }
  }

  function watch(element) {
    media = element;
    if (!watched.has(element)) {
      watched.add(element);
      element.addEventListener('playing', () => { media = element; refresh(); });
      element.addEventListener('emptied', () => { if (element === media) refresh(); });
    }
    refresh();
  }
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function (...args) { watch(this); return play.apply(this, args); };
  document.addEventListener('click', refresh, { capture: true, passive: true });
  window.__scdEqualizer = Object.freeze({
    configure(value) {
      settings = normalize(value);
      try { localStorage.setItem('scd.equalizer', JSON.stringify(settings)); } catch (_) {}
      for (const graph of graphs.values()) update(graph);
      refresh();
      return settings;
    }
  });
})();
