'use strict';
const $ = id => document.getElementById(id);
const all = selector => document.querySelectorAll(selector);
const send = (type, fields = {}) => window.ipc.postMessage(JSON.stringify({type, ...fields}));
const command = (type, value) => send('command', {command: {type, value}});
const mac = document.documentElement.dataset.platform === 'macos';
const paths = {
  back:'M15 5 8 12l7 7', forward:'m9 5 7 7-7 7',
  home:'M3 10 12 3l9 7v10H15v-6H9v6H3z',
  search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0ZM16 16l5 5',
  link:'M10 13a5 5 0 0 0 7 .2l3-3a5 5 0 0 0-7-7L11 5m3 6a5 5 0 0 0-7-.2l-3 3a5 5 0 0 0 7 7l2-2',
  feed:'M4 4a16 16 0 0 1 16 16M4 10a10 10 0 0 1 10 10M7 18.5a1.5 1.5 0 1 1-3 0 1.5 1.5 0 1 1 3 0',
  user:'M16 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM4 21a8 7 0 0 1 16 0',
  users:'M13 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM2 20a7 6 0 0 1 14 0M17 5a3.5 3.5 0 0 1 0 6.8M18 15q4 1 4 5',
  history:'M3 4v6h6M3 10a9 9 0 1 1 .6 6M12 7v6l3 2',
  minimize:'M4 12h16',maximize:'M5 5h14v14H5Z',restore:'M8 8V4h12v12h-4M4 8h12v12H4Z',close:'m5 5 14 14M19 5 5 19',
  library:'M4 4v16M9 4v16M14 4l6 16', plus:'M12 4v16M4 12h16',
  heart:'M20 5.7a5.5 5.5 0 0 0-8 .3A5.5 5.5 0 0 0 4 5.7C.5 9.3 3.5 14.5 12 21 20.5 14.5 23.5 9.3 20 5.7Z',
  note:'M9 17.5a3.5 2.5 0 1 1-7 0 3.5 2.5 0 1 1 7 0ZM9 17V6l12-3v12M21 14.5a3.5 2.5 0 1 1-7 0 3.5 2.5 0 1 1 7 0Z',
  wave:'M2 10v4M6 6v12M10 3v18M14 7v10M18 5v14M22 10v4',
  queue:'M3 5h18M3 12h9M3 19h9m4-10v11l6-5.5z',
  play:'M7 4 20 12 7 20Z',pause:'M6 5h4v14H6zM14 5h4v14h-4Z',
  previous:'M5 5h1v14H5zm14 0L8 12l11 7z',next:'M18 5h1v14h-1zM5 5l11 7L5 19z',
  shuffle:'M3 6h2c6 0 7 12 13 12h3m-3-3 3 3-3 3M3 18h2q3 0 5-4m4-5q2-3 4-3h3m-3-3 3 3-3 3',
  repeat:'m14 2 3 3-3 3M17 5H7a4 4 0 0 0-4 4v5m7 8-3-3 3-3m-3 3h10a4 4 0 0 0 4-4v-5',
  equalizer:'M5 3v7m0 4v7M12 3v11m0 4v3M19 3v3m0 4v11M3 10h4v4H3ZM10 14h4v4h-4ZM17 6h4v4h-4Z',
  volume:'M3 9h4l5-5v16l-5-5H3ZM16 8q4 4 0 8m3-11q6 7 0 14',
  low:'M3 9h4l5-5v16l-5-5H3ZM16 8q4 4 0 8',
  muted:'M3 9h4l5-5v16l-5-5H3ZM16 9l6 6m0-6-6 6',
  sidebar:'M3 4h18v16H3ZM15 4v16',
  expand:'M9 4H4v5m11-5h5v5M4 15v5h5m11-5v5h-5'
};
function icon(el, name, label, filled = false) {
  if (label) { el.title = label; el.setAttribute('aria-label', label); }
  const solid = filled || ['play','pause','previous','next','home'].includes(name);
  if (el.dataset.rendered === name + solid) return;
  el.dataset.rendered = name + solid;
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox','0 0 24 24');
  svg.setAttribute('aria-hidden','true');
  const path = document.createElementNS(ns,'path');
  for (const [k,v] of Object.entries({d: paths[name], stroke:'currentColor',fill:solid?'currentColor':'none',
    'stroke-width':solid?'1.4':'1.85','stroke-linecap':'round','stroke-linejoin':'round'})) path.setAttribute(k,v);
  svg.append(path);
  el.replaceChildren(svg);
}
all('[data-icon]').forEach(el => icon(el,el.dataset.icon,el.title));

const main = document.querySelector('main');
const site = $('site'), term = $('term'), volume = $('volume'), seek = $('progress');
let filter='all', linkMode=false, activeUrl='', currentState={}, received=0, details=true, narrowOverride=false;
let dragVolume=false, dragSeek=false, volumeChanged=-Infinity, seekChanged=-Infinity, percentTimer, noticeTimer;
const pressed = (el, on) => el.setAttribute('aria-pressed',String(!!on));
function layout() {
  const rect = site.getBoundingClientRect(), anchor = $('eq').getBoundingClientRect();
  const width = Math.min(516, innerWidth - 32), height = Math.min(348,innerHeight - 94);
  send('layout', {
    site:{x:rect.x,y:rect.y,width:rect.width,height:rect.height},
    panel:{x:Math.max(12, Math.round(anchor.right - width + 28)),y:Math.max(8,Math.round(anchor.top - height - 12)),width,height}
  });
}
function columns() {
  const visible = details && (innerWidth >= 1310 || narrowOverride);
  main.classList.toggle('compact', !visible);
  pressed($('details'),visible);
  layout();
}
new ResizeObserver(layout).observe(site);
window.addEventListener('resize',columns);
function mode(link, value) {
  linkMode=link;
  $('link').classList.toggle('active',link);
  term.placeholder=link ? 'Вставь ссылку SoundCloud' : 'Что хочешь включить?';
  icon($('searchIcon'),link?'link':'search');
  if (value !== undefined) term.value=value;
  $('clear').hidden = !term.value;
  term.focus(); term.select();
}
$('search').onsubmit = e => {
  e.preventDefault();
  const text=term.value.trim();
  if (!text) return;
  if (linkMode || /^(https?:\/\/)?(www\.|m\.|on\.)?soundcloud\.com\//i.test(text)) {
    command('open',text);
  } else command('search',text);
};
term.oninput = () => { $('clear').hidden = !term.value; };
$('clear').onclick = () => mode(false,'');
function filterLibrary() { send('library',{filter,query:$('filterText').value}); }
$('filterText').oninput = filterLibrary;
function setCover(img,url) {
  if ((img.dataset.cover || '') === (url || '')) return;
  img.dataset.cover=url || '';
  img.classList.remove('loaded');
  img.hidden=!url;
  img.onload=img.onerror=null;
  if (!url) { img.removeAttribute('src'); return; }
  // Keep lazy images in layout so the browser can detect their visibility.
  // Request a small thumbnail for a 52px row. Some uploads lack one size.
  const small=url.replace(/-t500x500\.(jpe?g|png|webp)$/i,'-large.$1');
  const [first,fallback]=img.loading==='lazy' ? [small,url] : [url,small];
  img.onload=()=>img.classList.add('loaded');
  img.onerror=()=>{
    if (fallback!==first && img.getAttribute('src')===first) img.src=fallback;
    else img.hidden=true;
  };
  img.referrerPolicy='no-referrer';
  img.src=first;
}
function entry(item, liked=false) {
  const button=document.createElement('button');
  button.className='entry';
  button.dataset.url=item.url;
  const thumb=document.createElement('span');
  thumb.className='cover' + (liked?' liked':'');
  icon(thumb,liked?'heart':'note',null,liked);
  if (item.artwork) {
    const img=document.createElement('img');
    img.loading='lazy'; img.alt=''; thumb.append(img);
    setCover(img,item.artwork);
  }
  const labels=document.createElement('span');
  labels.className='labels';
  const title=document.createElement('strong'), info=document.createElement('small');
  title.textContent=item.title;
  const kind=item.kind==='album'?'Альбом':item.kind==='station'?'Станция':'Плейлист';
  info.textContent=item.owner ? kind + ' • ' + item.owner : kind;
  labels.append(title,info); button.append(thumb,labels);
  button.title=item.title;
  return button;
}
function highlight() {
  all('.entry').forEach(el => el.classList.toggle('active',el.dataset.url === activeUrl));
}
function library({items, likes}) {
  const list = document.createDocumentFragment();
  if (likes) list.append(entry({title:'Любимые треки',url:'https://soundcloud.com/you/likes'}, true));
  items.forEach(item=>list.append(entry(item)));
  if (!list.childElementCount) {
    const p=document.createElement('p');
    p.className='empty';
    p.textContent=$('filterText').value ? 'Ничего не найдено' : 'Здесь пока пусто';
    list.append(p);
  }
  $('items').replaceChildren(list);
  highlight();
}
function time(value) {
  const seconds=Math.max(0,Math.floor(value || 0)), h=Math.floor(seconds/3600), m=Math.floor(seconds/60)%60;
  const pad = n=>String(n).padStart(2,'0');
  return (h?h+':'+pad(m):m)+':'+pad(seconds%60);
}
function paint(range) {
  range.style.setProperty('--fill', (100*Number(range.value)/Number(range.max))+'%');
}
function clock() {
  if (dragSeek || performance.now()-seekChanged < 450) return;
  const s=currentState;
  const position=Math.min(s.duration||0, (s.position||0)+(s.playing?(performance.now()-received)/1000:0));
  seek.max=s.duration||1;
  seek.value=position;
  $('elapsed').textContent=time(position);
  seek.setAttribute('aria-valuetext',time(position));
  paint(seek);
}
setInterval(clock,250);
function speaker() {
  const value=Number(volume.value);
  volume.title=value+'%';
  volume.setAttribute('aria-valuetext',volume.title);
  icon($('mute'),value===0?'muted':value<50?'low':'volume',value?'Выключить звук':'Включить звук');
  paint(volume);
}
function state(s) {
  currentState=s; received=performance.now();
  all('.track').forEach(box=>{
    const detail=box.closest('.details');
    box.querySelector('.title').textContent=s.hasTrack?s.title:(detail?'Пока ничего не играет':'Выберите трек');
    box.querySelector('.artist').textContent=s.hasTrack?s.artist:(detail?'Выбери трек на SoundCloud':'');
  });
  all('.hero img,.mini img').forEach(img=>setCover(img,s.artwork));
  all('[data-command=current]').forEach(btn=>btn.disabled=!s.url);
  all('[data-command=artist]').forEach(btn=>btn.disabled=!s.artistUrl);
  all('[data-track]').forEach(btn=>btn.disabled=!s.hasTrack);
  all('[data-transport=like]').forEach(btn=>{
    pressed(btn,s.liked);
    icon(btn,'heart',s.liked?'Убрать из любимых':'Добавить в любимые',s.liked);
  });
  all('[data-transport=toggleQueue]').forEach(btn=>pressed(btn,s.queueVisible));
  const repeat=document.querySelector('[data-transport=repeat]');
  repeat.dataset.repeat=s.repeat;
  repeat.title=s.repeat==='one'?'Повтор трека':s.repeat==='all'?'Повтор всех':'Повтор выключен';
  repeat.setAttribute('aria-label',repeat.title);
  pressed(repeat, s.repeat==='one'||s.repeat==='all');
  pressed(document.querySelector('[data-transport=shuffle]'),s.shuffle);
  icon($('play'),s.playing?'pause':'play',s.playing?'Пауза':'Воспроизвести');
  $('duration').textContent=time(s.duration);
  seek.disabled=!(s.duration>0);
  if (!dragVolume && performance.now()-volumeChanged>350) {
    volume.value=s.muted?0:Math.round((s.volume??1)*100);
    speaker();
  }
  clock();
}
function liveVolume() {
  volumeChanged=performance.now(); speaker();
  command('volume',Number(volume.value)/100);
  $('percent').textContent=volume.title; $('percent').hidden=false;
  clearTimeout(percentTimer); percentTimer=setTimeout(()=>{$('percent').hidden=true;},850);
}
volume.oninput=liveVolume;
volume.onpointerdown=()=>{dragVolume=true;};
seek.onpointerdown=()=>{dragSeek=true;};
for (const event of ['pointerup','pointercancel','blur']) {
  window.addEventListener(event,()=>{dragSeek=false;dragVolume=false;},true);
}
$('volumeGroup').addEventListener('wheel',e=>{
  if (!e.deltaY) return;
  e.preventDefault();
  const step=e.deltaMode===0 && Math.abs(e.deltaY)<25 ? 1 : 5;
  volume.value=Number(volume.value)-Math.sign(e.deltaY)*step;
  liveVolume();
},{passive:false});
seek.oninput=()=>{ paint(seek); $('elapsed').textContent=time(seek.value); };
seek.onchange=()=>{
  seekChanged=performance.now(); currentState.position=Number(seek.value); received=seekChanged;
  command('seek',Number(seek.value));
};
document.addEventListener('keydown',e=>{
  if(e.key==='Escape') {
    send('dismiss');
    if(linkMode) mode(false,'');
    term.blur();
  }
  if (mac && e.code==='F11' && !e.repeat) { e.preventDefault(); send('window',{action:'fullscreen'}); }
});
document.addEventListener('mousedown',e=>{
  if(!e.target.closest('#eq')) send('dismiss');
  if(e.button!==0) return;
  const x=e.clientX,y=e.clientY;
  if (!mac && !$('maximize').classList.contains('maximized')) {
    const edge=(y<5?'n':y>innerHeight-5?'s':'')+(x<5?'w':x>innerWidth-5?'e':'');
    if (edge) { send('resize',{edge}); return; }
  }
  if (e.target.closest('header') && !e.target.closest('form,button')) {
    send('window',{action:e.detail===2?'maximize':'drag'});
  }
});
document.addEventListener('mousemove',e=>{
  if(mac || $('maximize').classList.contains('maximized')) { document.body.style.cursor=''; return; }
  const x=e.clientX,y=e.clientY;
  const edge=(y<5?'n':y>innerHeight-5?'s':'')+(x<5?'w':x>innerWidth-5?'e':'');
  document.body.style.cursor=edge?edge+'-resize':'';
});
document.addEventListener('click',e=>{
  const button=e.target.closest('button');
  if(!button || button.disabled) return;
  const d=button.dataset;
  if (d.transport) {
    if (d.transport==='toggleMute') volumeChanged=-Infinity;
    command('transport', d.transport);
  } else if(d.action==='details') {
    details=main.classList.contains('compact');
    narrowOverride=details;
    columns();
    send('details',{visible:details});
  } else if(d.action) send(d.action);
  else if(d.command) command(d.command);
  else if(d.window) send('window',{action:d.window});
  else if(d.path) command('navigate',d.path);
  else if(d.url) command('open',d.url);
  else if(d.filter) {
    filter=filter===d.filter?'all':d.filter;
    all('[data-filter]').forEach(el=>pressed(el,filter===el.dataset.filter));
    filterLibrary();
  }
});
window.receive=(type,data)=>{
  switch(type) {
    case 'setup': details=data.details; columns(); pressed($('eq'),data.enabled); break;
    case 'state': state(data); break;
    case 'library': library(data); break;
    case 'navigation':
      activeUrl=data.url; highlight();
      $('back').disabled=!data.back; $('forward').disabled=!data.forward;
      break;
    case 'focus': mode(data==='link',data==='link'?'':undefined); break;
    case 'query': mode(false,data); term.blur(); break;
    case 'eqEnabled': pressed($('eq'),data); break;
    case 'panel': $('eq').setAttribute('aria-expanded',String(data)); break;
    case 'maximized':
      $('maximize').classList.toggle('maximized',data);
      icon($('maximize'),data?'restore':'maximize',data?'Восстановить':'Развернуть');
      break;
    case 'notice':
      $('notice').textContent=data; $('notice').hidden=false;
      clearTimeout(noticeTimer); noticeTimer=setTimeout(()=>{$('notice').hidden=true;},6000);
      break;
  }
};
send('ready');
columns();
