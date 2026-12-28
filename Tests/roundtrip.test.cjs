// Native window integration test for WKWebView and WebView2. Does not require
// browser debugging, user credentials, an audio device or an internet connection.
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const {once} = require('node:events');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const exe = process.platform === 'win32' ? 'SoundCloud.exe' : 'SoundCloud';
const app = path.resolve(__dirname, '../target/debug', exe);
const fixture = fs.readFileSync(path.join(__dirname, 'fixture.html'), 'utf8')
  .replace('https://i1.sndcdn.com/artworks-abc123-def456-t50x50.jpg', '')
  .replace('</body>', `<script>
    const timer = setInterval(() => {
      const config = JSON.parse(localStorage.getItem('scd.equalizer') || '{}');
      if (!config.enabled || config.gains[0] !== 6 || !log.includes('started')
          || !log.includes('toggle') || !window.__scd || window.__scd.state().playing
          || getComputedStyle(document.getElementById('bar')).visibility !== 'hidden'
          || innerWidth < 200 || innerHeight < 200) return;
      clearInterval(timer);
      document.getElementById('like').click();
    }, 75);
  </script></body>`);

async function run() {
  assert.ok(fs.existsSync(app), 'Run cargo build first');
  const server = http.createServer((_req, res) => {
    res.writeHead(200, {'Content-Type': 'text/html; charset=utf-8'});
    res.end(fixture);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'scd-window-test-'));
  fs.writeFileSync(path.join(root, 'settings.json'), '{}');
  let timeout;
  try {
    const env = {
      ...process.env,
      SCD_TEST_ORIGIN: 'http://127.0.0.1:' + server.address().port,
      SCD_TEST_DATA: root, SCD_TEST_UI: '1'
    };
    const child = spawn(app, ['scd://play'], {env, stdio: 'inherit'});
    timeout = setTimeout(() => {
      console.error('Native round trip timed out. Files:', fs.readdirSync(root));
      child.kill('SIGKILL');
    }, 35000);
    const [code, signal] = await once(child, 'exit');
    assert.equal(code, 0, 'Unexpected exit. Code ' + code + ', signal ' + signal);
    const eq = JSON.parse(fs.readFileSync(path.join(root, 'equalizer.json'), 'utf8'));
    assert.equal(eq.Enabled, true);
    assert.equal(eq.Preset, 'Больше баса');
    assert.deepEqual(eq.Gains, [6, 4, 1, 0, 0, 0]);
    console.log('PASS: native window, player controls, EQ popup, Web Audio configuration and shutdown');
  } finally {
    clearTimeout(timeout);
    server.close();
    await fs.promises.rm(root, {recursive: true, force: true, maxRetries: 8, retryDelay: 250})
      .catch(error => console.warn('Temporary profile in use:', error.code));
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
