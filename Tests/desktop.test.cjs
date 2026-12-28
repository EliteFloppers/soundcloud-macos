// Windows integration test. The debug binary creates two fresh WebView2 profiles
// and loads only a loopback fixture. Never attach to an existing user profile.
const {spawn} = require('node:child_process');
const {once} = require('node:events');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const assert = require('node:assert/strict');

const app = path.resolve(__dirname, '../target/debug/SoundCloud.exe');
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
const fixture = fs.readFileSync(path.join(__dirname,'fixture.html'),'utf8')
  .replace('https://i1.sndcdn.com/artworks-abc123-def456-t50x50.jpg','')
  .replace('<title>Fixture</title>', '<title>Fixture</title><meta name="color-scheme" content="dark">');
const calls = new Map();
let id=0, ready=false;
let child;
async function until(label, fn, limit=12000) {
  const end = Date.now()+limit;
  let last;
  while (Date.now()<end) {
    if (child && child.exitCode!==null) throw Error('App exited while waiting for '+label+' ('+child.exitCode+')');
    last=await fn();
    if(last) return last;
    await wait(100);
  }
  throw Error('Timed out waiting for '+label);
}

function connectDriver() {
  const lines = require('node:readline').createInterface({input:child.stdout});
  lines.on('line', line => {
    const message=JSON.parse(line);
    if(message.ready) { ready=true; return; }
    const callback = calls.get(message.id);
    if(!callback) return;
    calls.delete(message.id);
    clearTimeout(callback.timer);
    if(message.error) callback.reject(Error(message.error));
    else callback.resolve(message.pending ? null : message.result);
  });
  child.on('exit', () => {
    for(const {timer,reject} of calls.values()) {
      clearTimeout(timer);
      reject(Error('Test driver exited'));
    }
    calls.clear();
  });
}
async function target(view,title) {
  const call=(method,params={})=>new Promise((resolve,reject)=>{
    const key=++id;
    const timer=setTimeout(()=>{calls.delete(key);reject(Error('No response to '+method));},10000);
    calls.set(key,{resolve,reject,timer});
    child.stdin.write(JSON.stringify({id:key,view,method,params})+'\n');
  });
  const evaluate=async expression=>{
    const result=await call('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true,userGesture:true});
    if (!result) return;
    if (result.exceptionDetails) throw Error(title+' '+result.exceptionDetails.exception?.description);
    return result.result?.value;
  };
  await until(title, async () => await evaluate('document.title') === title);
  evaluate.callCDP=call;
  evaluate.click=selector=>evaluate('document.querySelector('+JSON.stringify(selector)+').click()');
  evaluate.capture=async filename=>{
    if(!process.env.SCD_TEST_SCREENSHOTS)return;
    const dir=path.resolve(__dirname,'../build/smoke');
    fs.mkdirSync(dir,{recursive:true});
    const {data}=await call('Page.captureScreenshot',{format:'png'});
    fs.writeFileSync(path.join(dir,filename+'.png'),Buffer.from(data,'base64'));
  };
  return evaluate;
}
async function run() {
  if (process.platform!=='win32') throw Error('This smoke test requires Windows and WebView2');
  assert.ok(fs.existsSync(app),'Run cargo build --features desktop-tests first');
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'scd-rust-test-'));
  const server=http.createServer((req,res)=>{
    res.writeHead(200,{'Content-Type':'text/html; charset=utf-8'});
    res.end(fixture);
  });
  server.listen(0,'127.0.0.1'); await once(server,'listening');
  const origin='http://127.0.0.1:'+server.address().port;
  fs.writeFileSync(path.join(root,'settings.json'),JSON.stringify({Zoom:1,ShowDetails:true,Presence:true}));
  fs.writeFileSync(path.join(root,'equalizer.json'),JSON.stringify({Enabled:false,Gains:[1,2,0,0,-2,-3],Preset:'Мой',SavedPresets:{'Мой':[1,2,0,0,-2,-3]}}));
  let shell,exited;
  try {
    child=spawn(app,[],{env:{...process.env,SCD_TEST_ORIGIN:origin,SCD_TEST_DATA:root,SCD_TEST_DRIVER:'1',WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS:'--mute-audio'},stdio:['pipe','pipe','inherit']});
    exited=once(child,'exit');
    connectDriver();
    await until('test driver (cargo build --features desktop-tests)',()=>ready,35000);
    shell=await target('shell','SoundCloud Desktop');
    const site=await target('site','Fixture');
    console.log('UI',await shell('[document.title,document.body?.childElementCount,typeof window.receive,typeof window.ipc,innerWidth,innerHeight]'));
    await until('local UI',()=>shell('typeof window.receive === "function" && !!document.querySelector(".entry")'));
    await until('player bridge',()=>site('Boolean(window.__scd && window.__scdEqualizer && document.querySelector("#scd-theme"))'));
    assert.equal(await site('getComputedStyle(document.querySelector("#bar")).visibility'),'hidden');
    // Exercise the same WebView2 deferral and opener handshake used by sign-in
    // dialogs, with no provider, credentials or browser session involved.
    await site('window.testPopup = window.open("about:blank", "scd-test-login", "popup,width=430,height=540"); true');
    await until('login popup with opener',()=>site('!!testPopup && !testPopup.closed && testPopup.opener === window'));
    await site('testPopup.close(); true');
    await until('login popup closes',()=>site('testPopup.closed'));
    await site('document.dispatchEvent(new KeyboardEvent("keydown",{code:"KeyF",ctrlKey:true,bubbles:true}))');
    await until('shortcut from site focuses search',()=>shell('document.activeElement?.id === "term"'));
    await shell('document.activeElement.blur()');
    console.log('PASS: login popup, opener, window.close and keyboard focus after returning to the player');
    const verifyLayout=async ()=>{
      const expected=await shell('(()=>{const r=document.querySelector("#site").getBoundingClientRect(); return [r.width,r.height]})()');
      await until('correct site bounds',async()=>{
        const actual=await site('[innerWidth,innerHeight]');
        return actual.every((x,i)=>Math.abs(x-expected[i])<3);
      });
      assert.equal(await shell('document.querySelector("footer").getBoundingClientRect().bottom<=innerHeight+1'),true);
    };
    await verifyLayout();
    // A lazy image with display:none never intersects the viewport. Its
    // placeholder must stay visible without taking the image out of layout.
    const cover='data:image/svg+xml,'+encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"><rect width="20" height="20" fill="orange"/></svg>');
    const sample={title:'Artwork',url:'https://soundcloud.com/fixture',artwork:cover};
    const width=await shell('window.receive("library",{items:['+JSON.stringify(sample)+'],likes:false}); document.querySelector(".entry img").getBoundingClientRect().width');
    assert.ok(width>0, 'The first cover must be laid out before loading');
    await until('visible playlist artwork',()=>shell('(()=>{const img=document.querySelector(".entry img");return img?.naturalWidth===20 && !img.hidden && getComputedStyle(img).opacity==="1"})()'));
    await shell('window.receive("library",{items:[],likes:true})');
    console.log('PASS: visible lazy-loaded library artwork without a network request');
    await shell.capture('desktop');
    await shell.click('#maximize');
    await until('maximize',()=>shell('document.querySelector("#maximize").classList.contains("maximized")'));
    await verifyLayout();
    await shell.capture('maximized');
    await shell.click('#maximize');
    await until('restore',()=>shell('!document.querySelector("#maximize").classList.contains("maximized")'));
    await verifyLayout();
    await shell.click('#details');
    await wait(250);
    await verifyLayout();
    console.log('PASS: shell size, maximization, restore, responsive layout and one visible player');
    await site('window.ipc.postMessage(JSON.stringify({type:"window",action:"quit"}))');
    await shell.click('#play');
    await until('initial play',()=>site('log.includes("started")'));
    await until('playback display',()=>shell('document.querySelector(".now .title").textContent==="Track Title"'));
    assert.equal(await shell('document.querySelector("#duration").textContent'),'3:35');
    await shell.click('.now [data-transport=like]');
    await until('like toggle',()=>site('window.__scd.state().liked'));
    await shell.click('[data-transport=shuffle]');
    await shell.click('[data-transport=repeat]');
    await shell.click('footer [data-transport=toggleQueue]');
    await until('transport',()=>site('(()=>{const s=window.__scd.state();return s.shuffle && s.repeat==="all" && s.queueVisible})()'));
    await shell.click('[data-transport=previous]'); await shell.click('[data-transport=next]');
    await until('next and previous',()=>site('log.includes("prev") && log.includes("next")'));
    assert.equal(await site('log.some(x=>x.startsWith("wrong:"))'),false);
    await shell('(()=>{const bar=document.querySelector("#progress");bar.value=90;bar.dispatchEvent(new Event("change"));})()');
    await until('seek',()=>site('Math.abs(window.__scd.state().position-90)<2'));
    console.log('PASS: actual WebView2 → Rust → player round trips for transport, metadata, queue and seek');

    const box=await shell('document.querySelector("#volume").getBoundingClientRect().toJSON()');
    const mouse=(type,fraction,extra={})=>shell.callCDP('Input.dispatchMouseEvent',{
      type, x:box.x+box.width*fraction, y:box.y+box.height/2, ...extra
    });
    await mouse('mousePressed',0.7,{button:'left',buttons:1,clickCount:1});
    await until('volume on press',()=>site('window.__scd.state().volume<0.85 && window.__scd.state().volume>0.60'));
    await mouse('mouseMoved',0.32,{button:'left',buttons:1});
    await until('volume while pressed',()=>site('window.__scd.state().volume<0.4'));
    await mouse('mouseReleased',0.32,{button:'left',clickCount:1});
    const before=await site('window.__scd.state().volume');
    await mouse('mouseWheel',0.45,{deltaX:0,deltaY:-120});
    await until('wheel up',async()=>Math.abs(await site('window.__scd.state().volume')-before-0.05)<0.001);
    await mouse('mouseWheel',0.45,{deltaX:0,deltaY:120});
    await until('wheel down',async()=>Math.abs(await site('window.__scd.state().volume')-before)<0.001);
    await shell.click('#mute');await until('mute',()=>site('window.__scd.state().muted'));
    await shell.click('#mute');await until('unmute',()=>site('!window.__scd.state().muted'));
    console.log('PASS: volume before mouse release, wheel up/down by 5%, mute and restore');
    await shell.click('#eq');
    const panel=await target('panel','Эквалайзер SoundCloud');
    await until('restored preset',()=>panel('document.querySelector("#presets").value==="Мой"'));
    await panel('(()=>{const p=document.querySelector("#presets");p.value="Больше баса";p.dispatchEvent(new Event("change"));})()');
    await until('preset in Web Audio',()=>site('JSON.parse(localStorage["scd.equalizer"]).gains[0]===6'));
    await panel.capture('eq');
    await panel('document.querySelector(".band").dispatchEvent(new KeyboardEvent("keydown",{key:"ArrowUp"}))');
    await until('live gain',()=>site('JSON.parse(localStorage["scd.equalizer"]).gains[0]===6.5'));
    await panel.click('#save');
    await panel('document.querySelector("#name").value="Настройка теста";document.querySelector("#custom").requestSubmit()');
    await until('persisted preset',()=>JSON.parse(fs.readFileSync(path.join(root,'equalizer.json'),'utf8')).SavedPresets['Настройка теста']?.[0]===6.5);
    await panel.click('#reset');
    await until('reset',()=>site('JSON.parse(localStorage["scd.equalizer"]).gains.every(x=>x===0)'));
    await panel.click('#enabled');
    await until('bypass',()=>site('!JSON.parse(localStorage["scd.equalizer"]).enabled'));
    await panel('document.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape"}))');
    await until('close with Escape',()=>shell('document.querySelector("#eq").getAttribute("aria-expanded")==="false"'));
    await shell.click('#eq');
    await until('panel reopen',()=>shell('document.querySelector("#eq").getAttribute("aria-expanded")==="true"'));
    await shell.click('#eq');
    await until('panel toggle',()=>shell('document.querySelector("#eq").getAttribute("aria-expanded")==="false"'));
    console.log('PASS: embedded EQ, migration, preset, adjustment, save, reset, bypass, Escape, reopen');
    await site('window.ipc.postMessage(JSON.stringify({type:"library",items:[{title:"Тест",owner:"Музыка",url:"https://soundcloud.com/test/sets/name",kind:"album"},{title:"Test",url:"https://soundcloud.com/p/sets/name",kind:"playlist"}]}))');
    await until('library',()=>shell('document.querySelectorAll(".entry").length===3'));
    await shell.click('[data-filter=albums]');
    await until('album filter',()=>shell('document.querySelectorAll(".entry").length===1 && document.querySelector(".entry strong").textContent==="Тест"'));
    await shell('document.querySelector("#filterText").value="other";document.querySelector("#filterText").dispatchEvent(new Event("input"))');
    await until('search library',()=>shell('document.querySelectorAll(".entry").length===0'));
    await shell('document.querySelector("#term").value="трек & море";document.querySelector("#search").requestSubmit()');
    await until('site search',()=>site('location.pathname==="/search" && new URLSearchParams(location.search).get("q")==="трек & море"'));
    await shell.click('.home');
    await until('SPA navigate',()=>site('location.pathname==="/discover"'));
    assert.equal(await site('window.__scd.state().playing'),true);
    await shell.capture('playing');
    const presence=path.join(root,'presence-v1.json');
    await until('presence state',()=>fs.existsSync(presence) && JSON.parse(fs.readFileSync(presence,'utf8')).state.title==='Track Title');
    console.log('PASS: typed library messages, filters, search, uninterrupted SPA navigation, Presence');
    child.stdin.end();
    const exit=await Promise.race([exited,wait(4000).then(()=>null)]);
    assert.equal(exit?.[0],0,'app must exit cleanly');
    assert.equal(fs.existsSync(presence),false,'stale presence after exit');
    console.log('PASS: clean shutdown');
  } finally {
    if(child?.exitCode===null) {
      child.kill();
      await Promise.race([exited,wait(4000)]);
    }
    server.close();
    const temp=path.resolve(os.tmpdir());
    if(path.dirname(path.resolve(root))===temp && path.basename(root).startsWith('scd-rust-test-')) {
      await wait(900);
      await fs.promises.rm(root,{recursive:true,force:true,maxRetries:6,retryDelay:250})
        .catch(e=>console.warn('Temporary profile still in use:',e.code));
    }
  }
}
run().catch(error=>{console.error(error);process.exitCode=1;});
