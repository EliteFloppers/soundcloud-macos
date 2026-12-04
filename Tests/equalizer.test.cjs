// Real Chromium Web Audio test: node Tests/equalizer.test.cjs [browser executable]
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const browser = process.argv[2] || [
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'
].find(fs.existsSync);
if (!browser) throw new Error('Pass a Chromium browser executable as the first argument');
const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'scd-eq-test-'));
// Use real offline rendering on a local fixture, without navigating to SoundCloud.
const script = fs.readFileSync(path.join(__dirname, '../WindowsApp/Resources/equalizer.js'), 'utf8')
  .replace('includes(location.hostname)', "includes('soundcloud.com')");
const fixture = `<!doctype html><body><pre id="result">RUNNING</pre><script>
const live = location.search === '?live';
const analysers = new Map();
if (live) {
  const connect = AudioNode.prototype.connect;
  AudioNode.prototype.connect = function (destination, ...args) {
    if (destination === this.context.destination) {
      if (!analysers.has(this.context)) analysers.set(this.context, this.context.createAnalyser());
      connect.call(this, analysers.get(this.context));
    }
    return connect.call(this, destination, ...args);
  };
} else window.AudioContext = window.OfflineAudioContext;
const messages = [];
window.chrome.webview = { postMessage: value => messages.push(value) };
${script}
async function render(gains, enabled, frequency, amplitude = 0.1) {
  window.__scdEqualizer.configure({ enabled, gains });
  const context = new OfflineAudioContext(1, 48000, 48000);
  const oscillator = context.createOscillator();
  oscillator.frequency.value = frequency;
  const gain = context.createGain(); gain.gain.value = amplitude;
  oscillator.connect(gain);
  if (gain.connect(context.destination) !== context.destination) throw Error('connect return value changed');
  gain.disconnect(context.destination);
  gain.connect(context.destination);
  oscillator.start();
  const samples = (await context.startRendering()).getChannelData(0).slice(24000);
  return Math.sqrt(samples.reduce((sum, sample) => sum + sample * sample, 0) / samples.length);
}
async function offline() {
  const flat = await render([0,0,0,0,0,0], true, 1000);
  if (Math.abs(flat - 0.1 / Math.sqrt(2)) > 0.0001) throw Error('Flat processing changes level');
  const bypass = await render([12,-12,12,-12,12,-12], false, 1000);
  if (Math.abs(bypass / flat - 1) > 0.001) throw Error('Bypass is not unity');
  const bass = [12,0,0,0,0,0];
  const low = await render(bass, true, 30);
  const high = await render(bass, true, 1000);
  if (low < flat * 3 || Math.abs(high / flat - 1) > 0.01) throw Error('A bass boost should boost bass without dropping the other frequencies');
  const selectivity = 20 * Math.log10(low / high);
  if (selectivity < 8) throw Error('Bass filter is ineffective: ' + selectivity);
  const vocal = [0,0,0,12,0,0];
  const mid = await render(vocal, true, 1000);
  const deep = await render(vocal, true, 30);
  if (20 * Math.log10(mid / deep) < 10) throw Error('Mid filter is ineffective');
  const loud = await render(vocal, true, 1000, 0.7);
  if (loud > 1 || loud < 0.7) throw Error('Boosted peaks are not bounded');
  const clamped = window.__scdEqualizer.configure({ enabled: true, gains: [99,-99,NaN] });
  if (JSON.stringify(clamped.gains) !== '[12,-12,0,0,0,0]') throw Error('Gain validation failed');
  if (JSON.parse(localStorage.getItem('scd.equalizer')).gains[0] !== 12) throw Error('Settings not persisted');
  const audio = document.createElement('audio');
  Object.defineProperty(audio, 'currentSrc', { value: 'https://example.invalid/audio.mp3' });
  audio.play().catch(() => {});
  if (!messages.some(message => message.status === 'restricted')) throw Error('Unsafe non-CORS source was not rejected');
  return 'PASS: flat, bypass, bass (' + selectivity.toFixed(1) + ' dB), mid, peak protection, reconnect, clamping, persistence, CORS safety';
}

function tone() {
  const count = 48000;
  const data = new DataView(new ArrayBuffer(44 + count * 2));
  const text = (offset, value) => [...value].forEach((letter, i) => data.setUint8(offset + i, letter.charCodeAt(0)));
  text(0, 'RIFF'); data.setUint32(4, data.byteLength - 8, true);
  text(8, 'WAVEfmt '); data.setUint32(16, 16, true);
  data.setUint16(20, 1, true); data.setUint16(22, 1, true);
  data.setUint32(24, count, true); data.setUint32(28, count * 2, true);
  data.setUint16(32, 2, true); data.setUint16(34, 16, true);
  text(36, 'data'); data.setUint32(40, count * 2, true);
  for (let i = 0; i < count; i++) data.setInt16(44 + i * 2, Math.sin(i * 2 * Math.PI * 1000 / count) * 2000, true);
  const audio = new Audio(URL.createObjectURL(new Blob([data], {type:'audio/wav'})));
  audio.loop = true;
  return audio;
}

async function liveMedia() {
  const first = tone(), second = tone();
  const config = enabled => window.__scdEqualizer.configure({enabled, gains: [0,0,0,12,0,0]});
  const level = async () => {
    await new Promise(resolve => setTimeout(resolve, 220));
    const analyser = [...analysers.values()][0];
    if (!analyser) throw Error('Media output did not connect');
    const samples = new Float32Array(analyser.fftSize);
    analyser.getFloatTimeDomainData(samples);
    return Math.sqrt(samples.reduce((sum, sample) => sum + sample * sample, 0) / samples.length);
  };
  await first.play();
  config(true);
  const boosted = await level();
  config(false);
  const dry = await level();
  if (boosted / dry < 3.8 || Math.abs(dry - 2000 / 32768 / Math.sqrt(2)) > 0.004)
    throw Error('Enabling or bypassing EQ during playback produced the wrong level: ' + [boosted, dry]);
  first.pause();
  config(true);
  await second.play();
  if (Math.abs(await level() / boosted - 1) > 0.08) throw Error('Next media element did not use configured EQ');
  second.pause();
  for (const media of [first, second]) URL.revokeObjectURL(media.src);
  return 'PASS: real media samples, enable and bypass during playback, next audio element';
}
(live ? liveMedia() : offline()).then(result => document.getElementById('result').textContent = result)
  .catch(error => document.getElementById('result').textContent = 'FAIL: ' + error.stack);
</script>`;
const filename = path.join(directory, 'test.html');
fs.writeFileSync(filename, fixture);
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
(async () => {
  const profile = path.join(directory, 'profile');
  const child = spawn(browser, ['--headless=new', '--disable-gpu', '--no-first-run',
    '--no-default-browser-check', '--autoplay-policy=no-user-gesture-required',
    '--user-data-dir=' + profile, '--remote-debugging-port=0', 'about:blank'], { stdio: 'ignore' });
  let socket;
  const exited = new Promise(resolve => child.once('exit', resolve));
  try {
    const activePort = path.join(profile, 'DevToolsActivePort');
    for (let i = 0; i < 150 && !fs.existsSync(activePort); i++) await delay(100);
    const [port, endpoint] = fs.readFileSync(activePort, 'utf8').trim().split(/\r?\n/);
    socket = new WebSocket('ws://127.0.0.1:' + port + endpoint);
    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
    let id = 0;
    const pending = new Map();
    const errors = [];
    socket.onmessage = event => {
      const message = JSON.parse(event.data);
      if (message.id && pending.has(message.id)) {
        const { resolve, reject } = pending.get(message.id); pending.delete(message.id);
        if (message.error) reject(Error(JSON.stringify(message.error))); else resolve(message.result);
      }
      if (message.method === 'Runtime.exceptionThrown') errors.push(message.params.exceptionDetails.text);
    };
    const command = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
      const key = ++id; pending.set(key, { resolve, reject });
      socket.send(JSON.stringify({ id: key, method, params, sessionId }));
    });
    const { targetId } = await command('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await command('Target.attachToTarget', { targetId, flatten: true });
    await command('Runtime.enable', {}, sessionId);
    for (const query of ['', '?live']) {
      await command('Page.navigate', { url: 'file:///' + filename.replaceAll('\\', '/') + query }, sessionId);
      let result;
      for (let i = 0; i < 200; i++) {
        const expression = `location.search === ${JSON.stringify(query)} && document.getElementById('result')?.textContent`;
        const response = await command('Runtime.evaluate', { expression, returnByValue: true }, sessionId);
        result = response.result?.value;
        if (result && result !== 'RUNNING') break;
        await delay(100);
      }
      if (!result?.startsWith('PASS:')) throw Error((result || 'No result') + ': ' + errors.join('; '));
      console.log(result);
    }
    await command('Browser.close');
  } finally {
    socket?.close(); child.kill();
    await Promise.race([exited, delay(3000)]);
    if (path.dirname(path.resolve(directory)) === path.resolve(os.tmpdir()) && path.basename(directory).startsWith('scd-eq-test-'))
      fs.rmSync(directory, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
