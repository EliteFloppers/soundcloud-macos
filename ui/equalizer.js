'use strict';
const $ = id=>document.getElementById(id);
const send = (type, fields={}) => window.ipc.postMessage(JSON.stringify({type, ...fields}));
const edit = (action,value) => send('adjust',{edit:{action,value}});
const labels=['60 Гц','150 Гц','400 Гц','1 кГц','2,4 кГц','15 кГц'];
const messages={
  active:'Обработка подключена',
  waiting:'Нажми Play на странице SoundCloud.',
  restricted:'Этот поток играет без эквалайзера.',
  unsupported:'Обработка звука недоступна.',
  ready:'Включи трек для проверки звука.'
};
let gains=[0,0,0,0,0,0], drag=null, status='ready';
const x = i => 66+i*72;
const y = gain => 86-gain*70/12;
const clamp = g => Math.max(-12,Math.min(12, Math.round(g*10)/10));
function updateStatus() {
  $('status').textContent=!$('enabled').checked?'Эквалайзер выключен':(messages[status]||messages.ready);
  $('plot').classList.toggle('active',$('enabled').checked);
}
function draw() {
  let path='M66 '+y(gains[0]);
  for(let i=1;i<6;i++) {
    path+=' C'+(x(i)-36)+' '+y(gains[i-1])+' '+(x(i)-36)+' '+y(gains[i])+' '+x(i)+' '+y(gains[i]);
  }
  $('curve').setAttribute('d',path);
  $('area').setAttribute('d',path+' L426 156 H66 Z');
  points.forEach((point,i)=>{
    const gain=gains[i], value=(gain>0?'+':'')+gain+' дБ';
    point.style.setProperty('--pos',100*y(gain)/182+'%');
    point.setAttribute('aria-valuenow',gain);
    point.setAttribute('aria-valuetext',value);
    point.querySelector('output').textContent=value;
  });
  updateStatus();
}
function change(i,gain) {
  gains[i]=clamp(gain);
  $('enabled').checked=true;
  $('presets').selectedIndex=0;
  draw();
  edit('setGains',gains);
}
function move(e,i) {
  const box=$('plot').getBoundingClientRect();
  change(i,(86-(e.clientY-box.top)*182/box.height)*12/70);
}
const points=labels.map((label,i)=>{
  const button=document.createElement('button');
  button.className='band';
  button.style.left=100*x(i)/460+'%';
  button.setAttribute('role','slider');
  button.setAttribute('aria-label',label);
  button.setAttribute('aria-orientation','vertical');
  button.setAttribute('aria-valuemin',-12);
  button.setAttribute('aria-valuemax',12);
  const text=document.createElement('span');
  text.textContent=label;
  button.append(document.createElement('b'),document.createElement('output'),text);
  button.onpointerdown=e=>{
    if(e.button!==0) return;
    button.setPointerCapture(e.pointerId); drag=i; move(e,i);
  };
  button.onpointermove=e=>{if(drag===i && button.hasPointerCapture(e.pointerId)) move(e,i);};
  button.onlostpointercapture=()=>{drag=null;};
  button.ondblclick=()=>change(i,0);
  button.onkeydown=e=>{
    const step=e.shiftKey ? 0.1 : 0.5;
    switch(e.key) {
      case 'ArrowLeft': points[Math.max(0,i-1)].focus(); break;
      case 'ArrowRight': points[Math.min(5,i+1)].focus(); break;
      case 'ArrowUp': change(i,gains[i]+step); break;
      case 'ArrowDown': change(i,gains[i]-step); break;
      case 'Home': change(i,-12); break;
      case 'End': change(i,12); break;
      case 'Enter': change(i,0); break;
      default:return;
    }
    e.preventDefault();
  };
  $('bands').append(button);
  return button;
});
function saveMode(open) {
  $('custom').hidden=!open; $('options').hidden=open;
  if(open) { $('name').value=''; $('name').focus(); }
}
$('save').onclick=()=>saveMode(true);
$('cancel').onclick=()=>saveMode(false);
$('custom').onsubmit=e=>{ e.preventDefault(); edit('save',$('name').value.trim()); };
$('enabled').onchange=()=>{updateStatus();edit('enable',$('enabled').checked);};
$('presets').onchange=()=>edit('preset',$('presets').value);
$('reset').onclick=()=>edit('reset');
$('close').onclick=()=>send('dismiss');
document.addEventListener('keydown',e=>{
  if(e.key==='Escape') {
    if(!$('custom').hidden) saveMode(false); else send('dismiss');
  }
});
window.receive=(type,data)=>{
  if(type==='settings') {
    if(drag!==null) return;
    const {eq,names}=data;
    $('enabled').checked=eq.Enabled;
    $('presets').replaceChildren(...names.map(label=>new Option(label,label)));
    $('presets').value=eq.Preset;
    gains=eq.Gains;
    saveMode(false);
    draw();
  } else if(type==='status') {
    status=data; updateStatus();
  } else if(type==='error') $('status').textContent=data;
};
draw();
send('ready');
