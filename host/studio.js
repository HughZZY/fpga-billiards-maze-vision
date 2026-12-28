'use strict';
const $=id=>document.getElementById(id),all=s=>Array.from(document.querySelectorAll(s));
const token=document.querySelector('meta[name="key"]').content;
const plane=$('plot').getContext('2d'),camera=$('mini').getContext('2d');
const palettes=['#ffffff','#ff9d45','#57dbff','#60f595','#ff52d9','#ff52d9','#ff52d9','#ff52d9'];
let state=null,d=null,picture=0,lastPic=0,errorTimer,reviewId,lastTest=null,dirtyUntil=0;
let frame=new Image();
function loadFrame(src,id){
  // Keep the last fully decoded image until its replacement is ready.
  const next=new Image();
  next.onload=()=>{
    if(picture!==id)return;
    frame=next;lastPic=performance.now();preview();
  };
  next.src=src;
}
function msg(t){
  clearTimeout(errorTimer);$('toast').textContent=t;$('toast').hidden=false;
  errorTimer=setTimeout(()=>$('toast').hidden=true,3000);
}
function val(id){return Number($(id).value)}
function text(id,v){if($(id).textContent!==String(v))$(id).textContent=v}
function set(id,v){
  if($(id).matches(':active')||performance.now()<dirtyUntil)return;
  if($(id).tagName==='SELECT'&&($(id).value===String(v)||selectOpen($(id))))return;
  $(id).value=v;if($(id+'Out'))text(id+'Out',v);
}
const selectOpen=el=>CSS.supports('selector(select:open)')&&el.matches('select:open');
async function send(cmd,value,extra={}){
  try{
    if(cmd==='pocket')$('lock').disabled=true;
    const reply=await fetch('/control',{method:'POST',headers:{'Content-Type':'application/json','X-Oracle':token},
      body:JSON.stringify({cmd,value,...extra})});
    const response=await reply.json();
    if(reply.status===403){location.reload();return false}
    if(!reply.ok || response.error)throw Error(response.error||'发送失败');
    if(cmd!=='pair')dirtyUntil=performance.now()+330;
    return response;
  }catch(e){msg(e.message);return false}
}
function slider(parent,id,title,min,max,step,handler){
  const lab=document.createElement('label'),input=document.createElement('input'),out=document.createElement('output');
  input.type='range';input.id=id;input.min=min;input.max=max;input.step=step;input.setAttribute('aria-label',title);
  out.id=id+'Out';lab.append(title,input,out);$(parent).append(lab);
  let delayWrite;
  lab.className='range';input.oninput=()=>{text(id+'Out',input.value);dirtyUntil=performance.now()+480;clearTimeout(delayWrite);delayWrite=setTimeout(handler,60)};
  input.onchange=()=>{clearTimeout(delayWrite);handler()};
}
for(const b of all('[data-option]'))b.onclick=()=>{
  const i=+b.dataset.option;
  if(!b.disabled&&d.options?.[i])send('option',i);
};
for(const b of all('[data-direction]'))b.onclick=()=>send('direction',+b.dataset.direction);
$('compareClose').onclick=()=>send('glare',1);
function tabletProfile(data){
  if(data?.build==='dc'){
    const dim=data.level>0&&(data.level<=21||data.level<28&&data.threshold===46);
    return dim?[46,324,552]:[98,296,484];
  }
  return data?.build==='db'?[86,280,444]:data?.build==='da'?[86,300,480]:[63,292,508];
}
$('fixCue').onclick=$('calibrate').onclick=async()=>{
  const [floor,red,blue]=tabletProfile(d);
  if(await send('wb',null,{mode:2,red,blue}))await send('threshold',floor)
};
const names=['橙球','黄球','蓝球'],fills=['#ff8b20','#efd115','#3355f3'];
const fields={a:'shotAngle',p:'shotpower',n:'objectCount',v:'catchSpeed'};
const waiting=new Map();
let edits={},writer=null;
const controlsNow=()=>state?.tablet?.controls;
// A camera update between pointerdown and click must not silently
// substitute another route or a different action under the pointer.
const guarded='[data-option],#centerCue,#useGuide,#lock,#copy,#padPlay';
function clickTarget(b){
  if(b.disabled||!d||!state?.online)return null;
  if(b.id==='padPlay')return [d.scene,controlsNow()?.phase].join('/');
  const route=b.hasAttribute('data-option')?d.options?.[+b.dataset.option]:d.guide||d;
  if(!route)return null;
  const id=[d.scene,d.selected,d.request,route.pocket,!!route.bank];
  if(b.id==='centerCue'){
    const band=state.band;
    if(!band)return null;
    id.push((band.center+Math.trunc((band.lo+band.hi)/2)+3600)%3600);
  }
  if(b.id==='useGuide'||b.id==='copy')id.push(route.angle,route.power);
  return id.join('/');
}
let pressed;
document.addEventListener('pointerdown',event=>{
  const button=event.target.closest(guarded);
  pressed=button?{button,target:clickTarget(button)}:null;
},true);
document.addEventListener('pointercancel',()=>{pressed=null},true);
document.addEventListener('click',event=>{
  const start=pressed;pressed=null;
  if(!start||!event.detail||start.button!==event.target.closest(guarded))return;
  if(start.target!=null&&start.target===clickTarget(start.button))return;
  event.preventDefault();event.stopImmediatePropagation();
  msg('当前状态已变化，请重新选择');
},true);
function changePad(k,v){
  waiting.set(k,{v,until:performance.now()+900});
  edits[k]=v;
  if(!writer)writer=drain();
}
async function drain(){
  while(Object.keys(edits).length){
    const values=edits;edits={};
    if(controlsNow())await send('pad',values);
    else if(values.p!=null)await send('shotpower',values.p);
    await new Promise(resolve=>setTimeout(resolve,35));
  }
  writer=null;
}
function track(k,id,scale){
  const input=$(fields[k]),bar=$(id);
  function update(v){
    bar.value=v;input.value=(v/scale).toFixed(scale===10?1:0);changePad(k,v)
  }
  bar.oninput=()=>update(+bar.value);
  input.onchange=()=>{
    if(!input.value||!input.checkValidity()){
      input.value=k==='p'?d.shot_power:(controlsNow()?.a/10||0).toFixed(1);return
    }
    update(Math.round(+input.value*scale))
  };
  input.onkeydown=e=>{if(e.key==='Enter')input.blur()};
  return update;
}
const turn=track('a','rotateSlider',10);
track('p','powerSlider',1);
$('less').onclick=()=>turn((Math.round(val('shotAngle')*10)+3599)%3600);
$('more').onclick=()=>turn((Math.round(val('shotAngle')*10)+1)%3600);
$('objectCount').onchange=()=>changePad('n',val('objectCount'));
$('catchSpeed').onchange=()=>changePad('v',val('catchSpeed'));
for(let i=1;i<=8;i++){
  const b=document.createElement('button');b.textContent=i;b.setAttribute('aria-label','拦截 '+i+' 区');
  b.onclick=()=>changePad('z',i);$('zones').append(b);
}
$('useGuide').onclick=()=>{
  const g=d.guide||d;
  if(d.held||(!d.guide&&!d.plan_valid))return;
  turn(Math.round(g.angle*10)%3600);
  $('powerSlider').value=$('shotpower').value=g.power;changePad('p',g.power);
};
let acting=false;
for(const name of ['Play','Reset','Shuffle','Replay'])$('pad'+name).onclick=async()=>{
  if(acting||!controlsNow())return;
  const phase=controlsNow().phase;acting=true;
  try{if(writer)await writer;await send('action',name.toLowerCase(),{phase})}
  finally{setTimeout(()=>acting=false,230)}
};
function padView(pool,intercept,comparing,aiming){
  const p=state.online&&state.tablet?.scene===d.scene&&controlsNow();
  const phase=p?.phase,show=!!p&&!comparing;
  const busy=['roll','halt','flight','rest'].includes(phase),ready=phase==='ready';
  $('cueControl').hidden=!pool||comparing;
  // Keep the desk in place even if a heartbeat or a camera frame is lost.
  $('connectCue').hidden=!pool||state.fixture;
  text('connectCue',show?'平板同步':'连接平板');
  $('catchControl').hidden=!intercept;
  $('padActions').hidden=comparing||d.scene===3;
  for(const [k,id] of Object.entries(fields)){
    let v=p?.[k]??(k==='p'?d.shot_power:null);
    if(v==null)continue;
    const wait=waiting.get(k);
    if(wait&&v!==wait.v&&performance.now()<wait.until)continue;
    waiting.delete(k);
    if(!$(id).matches(':active') && (document.activeElement!==$(id)||$(id).tagName==='SELECT'&&!selectOpen($(id)))
        && +$(id).value!==v/(k==='a'?10:1))
      $(id).value=k==='a'?(v/10).toFixed(1):v;
    const s=k==='a'?$('rotateSlider'):k==='p'?$('powerSlider'):null;
    if(s&&!s.matches(':active'))s.value=v;
  }
  for(const el of $('turnControl').querySelectorAll('button,input'))el.disabled=!ready;
  $('powerSlider').disabled=$('shotpower').disabled=!state.online||!!d.rolling||!!p&&!ready;
  $('objectCount').disabled=!show||busy||phase==='dark';
  $('catchSpeed').disabled=!show||busy;
  for(const [i,b] of [...$('zones').children].entries()){
    b.disabled=!show||p.latched||phase==='landed';
    b.classList.toggle('on',p?.z===i+1);b.setAttribute('aria-pressed',String(p?.z===i+1));
  }
  $('useGuide').hidden=!pool;
  $('useGuide').disabled=!ready||aiming||d.held||d.rolling||!(d.guide||(d.locked&&d.plan_valid));
  $('padReplay').hidden=!pool;
  $('padReplay').disabled=!show||busy||phase==='dark'||!p?.replay;
  $('padShuffle').disabled=$('padReset').disabled=!show||busy||phase==='dark';
  $('padPlay').disabled=!show||phase==='dark'||acting||!!p?.pending;
  for(const b of all('header [data-scene]'))b.disabled=busy||phase==='dark';
  text('padPlay',({roll:'暂停',halt:'继续',clear:'下一局',ready:'出杆',flight:'暂停',rest:'继续',
    landed:'下一球',idle:'发球',maze:'验路',path:'隐藏路线'})[phase]||(pool?'出杆':intercept?'发球':'验路'));
  text('padShuffle',intercept?'换球':'换局');
  return p;
}
function white(mode){send('wb',null,{mode,red:val('red'),blue:val('blue')})}
function grade(){
  send('grade',null,{curve:val('curve'),nr:val('nr'),lift:val('lift'),contrast:val('contrast'),sat:val('sat'),
    sharp:Number($('sharp').checked),freeze:Number($('freeze').checked)});
}
slider('wbRange','red','红增益',128,1020,4,()=>white(2));
slider('wbRange','blue','蓝增益',128,1020,4,()=>white(2));
slider('gradeRange','lift','亮度',-64,64,1,grade);
slider('gradeRange','contrast','对比度',64,192,1,grade);
slider('gradeRange','sat','饱和度',0,224,1,grade);
slider('calibration','floor','识别阈值',24,240,1,()=>send('threshold',val('floor')));
slider('calibration','radius','球半径',3,48,1,()=>send('radius',val('radius')));
slider('edgeRange','edge','边缘阈值',1,255,1,()=>send('edge',val('edge')));
const effects=all('[data-fx]').map(el=>el.textContent);
for(const b of all('[data-fx]'))b.onclick=()=>send('variant',+b.dataset.fx);
$('split').onchange=()=>send('split',+$('split').checked);
$('resetFx').onclick=async()=>{if(await send('variant',0)){await send('edge',28);await send('split',0)}};
const coeff=n=>(n/1000).toFixed(3);
async function pairing(value=null){
  const data=await send('pair',value);if(!data)return;
  $('address').replaceChildren(...data.choices.map(ip=>new Option(ip,ip)));
  $('openPair').disabled=!data.choices.length;
  if(!data.choices.length)$('address').add(new Option('无局域网地址',''));
  $('pairStart').hidden=!!data.url;$('pairDetails').hidden=!data.url;
  $('pairCode').hidden=!data.qr;
  if(data.qr)$('pairCode').src=data.qr;else $('pairCode').removeAttribute('src');
  text('pairURL',data.url||'');
  if(!$('linkDialog').open)$('linkDialog').showModal();
}
$('connectCue').onclick=$('pair').onclick=()=>pairing();
$('alignScene').onclick=()=>{if(Number.isInteger(state?.tablet?.scene))send('scene',state.tablet.scene)};
$('dismiss').onclick=()=>$('linkDialog').close();
$('openPair').onclick=()=>pairing($('address').value);
$('closePair').onclick=()=>pairing('off');
for(const el of all('[data-cmd]'))el.onchange=()=>send(el.dataset.cmd,val(el.id));
for(const el of all('[data-page]'))el.onclick=()=>{
  all('[data-page]').forEach(k=>k.classList.toggle('on',k===el));
  all('.page').forEach(k=>k.hidden=k.id!==el.dataset.page);
};
for(const k of ['wb','glare','key','scene'])for(const b of all('[data-'+k+']'))b.onclick=()=>{
  const v=b.dataset[k];if(k==='scene' && v==='3')document.querySelector('[data-page=effects]').click();if(k==='wb')white(+v);else send(k,k==='key'?v:+v);
};
for(const id of ['sharp','freeze','curve','nr'])$(id).onchange=grade;
for(const id of ['audit','assist'])$(id).onchange=()=>send(id,Number($(id).checked));
$('stream').onchange=()=>send('stream',$('stream').value);
$('actual').onchange=()=>{if(val('actual')>=0)send('result',val('actual'),{id:reviewId})};
$('resetGrade').onclick=async()=>{
  await send('grade',null,{curve:1,nr:2,lift:0,contrast:128,sat:128,sharp:0,freeze:0});
  white(0);
};
$('restore').onclick=()=>send('restore');
$('trial').onclick=()=>send('trial',val('sigma'));
$('sigma').onchange=()=>{if(!state?.checking)send('sigma',val('sigma'))};
$('copy').onclick=async()=>{
  if(!d?.plan_valid && !d?.guide)return;
  const g=d.guide||d;
  const v=g.angle.toFixed(1)+'°　力度 '+g.power+'　'+g.pocket+' 号袋　摩擦系数 '+coeff(d.friction);
  try{await navigator.clipboard.writeText(v);msg('已复制本杆参数')}catch{msg('复制失败，请允许访问剪贴板')}
};
$('mini').onclick=e=>{
  if($('color').hidden)return;
  if(!frame.naturalWidth || performance.now()-lastPic>2500)return msg('请先打开图像取样');
  const r=e.currentTarget.getBoundingClientRect();
  const x=Math.floor(1024*(e.clientX-r.left)/r.width),y=Math.floor(600*(e.clientY-r.top)/r.height);
  send('pick',null,{x,y});msg('参考区域已选 · '+x+' / '+y);
};
function preview(){
  const c=camera;
  if(frame.naturalWidth && state?.stream!=='fast' && !state?.fixture)c.drawImage(frame,0,0,1024,600);
  else {c.fillStyle='#f3f6f9';c.fillRect(0,0,1024,600)}
  if(!d || !state.online || d.scene===3 || (state.stream!=='fast' && ($('color').hidden || d.wbmode!==3)))return;
  c.lineWidth=3;
  d.objects.concat(d.extras||[]).forEach(([x,y,n],j)=>{
    if((j>=8?!n:!(d.mask>>j&1)) || (!d.table_ok && (j<4 || j>=8)))return;
    c.strokeStyle=j>=8?fills[j-7]:palettes[j];const r=19;
    c.strokeRect(x-r,y-r,r*2,r*2);
    c.beginPath();c.moveTo(x-7,y);c.lineTo(x+7,y);c.moveTo(x,y-7);c.lineTo(x,y+7);c.stroke();
  });
  if(d.wbmode===3){c.strokeStyle='#85ebc4';c.strokeRect(d.patch[0]-32,d.patch[1]-32,64,64)}
}
function dial(c,x,y,r,color,w=0){
  c.beginPath();c.arc(x,y,r,0,2*Math.PI);c.fillStyle=c.strokeStyle=color;c.lineWidth=w||1;w?c.stroke():c.fill()
}
function poly(c,points,color,width=3,dash=[]){
  c.beginPath();for(const p of points)c.lineTo(...p);c.setLineDash(dash);c.strokeStyle=color;c.lineWidth=width;c.stroke();c.setLineDash([]);
}
const wells=[[43,43],[480,43],[917,43],[43,437],[480,437],[917,437]];
function lane(c,a,b,color){
  const length=Math.hypot(a[0]-b[0],a[1]-b[1]);
  if(length<1)return;
  c.save();c.lineCap='round';c.globalAlpha*=.13;poly(c,[a,b],color,36);c.restore();
  for(let t=17;t<length-10;t+=17)dial(c,a[0]+(b[0]-a[0])*t/length,a[1]+(b[1]-a[1])*t/length,2.6,color)
}
let bagMap=null,scanVersion=0;
function mapFresh(){
  if(!bagMap||!d?.optical?.cue||(!d.balls_ok&&!d.held)||d.rolling||d.locked||d.local||
      d.scene!==0||!state.online||bagMap.selected!==d.selected)return false;
  const current=[d.optical.cue,...d.optical.balls];
  return bagMap.geometry.every((p,i)=>p&&current[i]?Math.hypot(p[0]-current[i][0],p[1]-current[i][1])<1.4:!p&&!current[i]);
}
$('bagScan').onclick=async()=>{
  const version=++scanVersion;
  if(bagMap){bagMap=null;insight();return}
  const res=await send('bags');
  if(!res||version!==scanVersion)return;
  bagMap=res;
  if(!mapFresh()){bagMap=null;msg('球位已改变，重新分析')}
  else if(!bagMap.bags.some(Boolean)){bagMap=null;msg('当前未找到可用的直入或一库路线')}
  insight();
};
function bagAt(e){
  if(!mapFresh())return -1;
  const r=$('plot').getBoundingClientRect();
  const x=(e.clientX-r.left)*960/r.width,y=(e.clientY-r.top)*480/r.height;
  return wells.findIndex(([u,v],i)=>bagMap.bags[i]&&Math.hypot(x-u,y-v)<=40);
}
$('plot').onpointermove=e=>{
  const i=bagAt(e),b=i>=0?bagMap.bags[i]:null;
  $('plot').style.cursor=b?'pointer':'';
  $('plot').title=b?(i+1)+' 号袋 · '+(b.bank?'一库':'直入')+' '+b.angle.toFixed(1)+'°':'';
};
$('plot').onclick=async e=>{
  const i=bagAt(e);if(i<0)return;
  const pocket=d.request===i?0:i+1;
  if(await send('pocket',pocket))await send('direction',0);
};
function plot(){
  let c=plane,registered=(d?.table_ok||d?.held)&&state?.online;
  const g=d?.guide||d;
  const solved=registered&&d.scene===0&&!d.aiming&&(d.guide||((d.locked||!['d7','d8','d9','da','db','dc'].includes(d.build))&&d.plan_valid&&d.blocked==null));
  const seen=registered&&d?.scene===0?d.optical:null,trace=seen?.trace;
  const actual=registered?d.forecast:null;
  c.globalAlpha=1;c.setTransform(1480/960,0,0,740/480,0,0);c.fillStyle='#f1f4f7';c.fillRect(0,0,960,480);
  c.fillStyle=seen||solved?'#e5f4ed':'#f8fafc';c.fillRect(31,31,898,418);
  c.lineWidth=2;c.strokeStyle=solved?'#71a694':'#cbd5e0';c.strokeRect(30,30,900,420);
  c.strokeStyle='#d3dde8';c.lineWidth=1;
  c.strokeRect(480,31,1,418);dial(c,480,240,49,'#d3dde8',1.7);
  if(!d || d.scene===0){
    wells.forEach(([x,y],i)=>{
      const on=solved&&g.pocket===i+1 || actual?.pockets?.includes(i+1);
      dial(c,x,y,26,on?'#1466c5':'#e2e8ef');
      const route=bagMap?.bags[i];
      if(route)dial(c,x,y,33,route.bank?'#c57805':'#008159',5);
      c.fillStyle=on?'#ffffff':'#536276';c.font='600 23px Consolas';c.textAlign='center';c.textBaseline='middle';c.fillText(i+1,x,y+1);
    });
  }
  if(!solved&&!seen)return;
  c.lineCap='round';c.lineJoin='round';
  let w=seen?.cue,balls=(seen?.balls||[]).slice();
  if(trace && w && !d.rolling){
    poly(c,[seen.marker,w],'#707b84',7);dial(c,...seen.marker,9,'#00af58');
    if(!solved)lane(c,w,trace.end,'#b57914');
  }
  if(solved){
    w=g.cue;const route=g.route||[d.target,wells[g.pocket-1]];balls[d.selected||0]=route[0];
    lane(c,w,g.ghost,'#b57914');
    for(let i=1;i<route.length;i++)lane(c,route[i-1],route[i],'#b57914');
    dial(c,...g.ghost,18,'#536782',2);
  }
  if(actual)actual.paths.forEach((path,i)=>{
    if(path.length<2)return;
    const ink=i?'#008159':'#126cce';
    poly(c,path,'#ffffffbc',7);poly(c,path,ink,3.5);
    for(let j=1;j<path.length;j++){
      const [x,y]=path[j-1],[u,v]=path[j],len=Math.hypot(u-x,v-y);
      if(len<36)continue;
      const dx=(u-x)/len,dy=(v-y)/len;
      for(let t=Math.min(.6*len,80);t<len-10;t+=125){
        const a=x+t*dx,b=y+t*dy;
        poly(c,[[a-8*dx+5*dy,b-8*dy-5*dx],[a,b],[a-8*dx-5*dy,b-8*dy+5*dx]],ink,3);
      }
    }
    if(actual.pockets[i]>0)dial(c,...wells[actual.pockets[i]-1],28,ink,4);
    else {const last=path[path.length-1];dial(c,...last,18,ink,2.6);dial(c,...last,4,ink)}
  });
  if(w){dial(c,...w,18,'#20b7e0');dial(c,...w,12,'#fff')}
  balls.forEach((p,i)=>{if(p){dial(c,...p,18,fills[i]);dial(c,...p,18,'#243f663b',1.5)}});
  if(!solved)return;
  if(state.active && state.shots.length){
    const s=state.shots[0];
    for(const [origin,line] of [[s.cue,s.cue_trail],[s.target,s.trail]]){
      if(!line.length)continue;
      poly(c,[origin,...line],'#1262d6',4);dial(c,...line[line.length-1],9,'#1262d6')
    }
  }
}
function stats(s){
  const r=s.shots[0],res=r?.review;
  if(r?.id!==reviewId){reviewId=r?.id;$('actual').value=r?.actual??-1}
  if(document.activeElement!==$('actual'))$('actual').value=r?.actual??-1;
  $('actual').disabled=!r;$('trial').disabled=!r || s.checking;$('sigma').disabled=s.checking;
  text('trial',s.checking?'推演中…':'重新推演');
  const cache=JSON.stringify([res,s.shots.map(v=>[v.id,v.actual,v.delta,v.near,v.source]),s.checking]);
  if(cache===lastTest)return;lastTest=cache;
  text('run',r?'第 '+r.id+' 杆直入概率':'直入概率');
  text('rate',s.checking?'…':res?.rates?res.hit_pct+'%':'—');
  text('samples',res?.rates?(res.cuda?'GPU':'CPU')+' · '+res.samples.toLocaleString():'');
  text('center',r?r.angle.toFixed(1)+'°':'预测角度');
  if(res?.error)msg(res.error);
  $('bars').replaceChildren();
  (res?.rates||Array(13).fill(0)).forEach((v,i)=>{
    const bar=document.createElement('div');
    bar.style.height=v+'%';
    if(res?.rates)bar.title=((r.angle+360+res.offset[i])%360).toFixed(1)+'°　'+v+'%';
    $('bars').append(bar);
  });
  $('history').replaceChildren();
  for(const item of s.shots){
    const row=document.createElement('tr');
    for(const v of [item.id,names[item.selected||0],item.angle.toFixed(1)+'°',coeff(item.friction),item.pocket,
        item.review?.rates?item.review.hit_pct+'%':'—',item.delta==null?'—':item.delta+'°',
        item.near?item.near+' 号袋附近':'—',item.actual==null?'—':(item.source==='平板'?'平板 ':'')+(item.actual||'未进袋'),
        item.entered==null?'—':item.entered?'是':'否']){
      const td=document.createElement('td');td.textContent=v;if(v==='否')td.className='bad';row.append(td)
    }
    $('history').append(row)
  }
}
let finishedPlot='';
function plotCatch(r){
  const key=r.landed?JSON.stringify(r):'';
  if(key&&key===finishedPlot)return;
  finishedPlot=key;
  const c=plane,actual=r.landed;
  c.save();c.setTransform(1480/960,0,0,740/480,0,0);
  c.fillStyle='#f3f7fb';c.fillRect(0,0,960,480);
  c.textAlign='center';c.textBaseline='middle';
  for(let z=1;z<=8;z++){
    const x=120*(z-1),mid=x+60;
    if(z%2===0){c.fillStyle='#ecf2f7';c.fillRect(x,0,120,480)}
    if(z===r.zone){
      c.fillStyle='#d7e8fd';c.fillRect(x,0,120,480);
      c.font='bold 23px Segoe UI';c.fillStyle='#13599f';c.fillText('FPGA',mid,32);
    }
    if(z===r.player){c.fillStyle='#118257';c.fillRect(x+6,464,108,11)}
    if(z===actual){c.fillStyle=r.player===actual?'#147d53':'#b65227';c.fillRect(x+5,379,110,75)}
    c.fillStyle=z===actual?'white':z===r.zone?'#13599f':'#70859b';
    c.font='bold 38px Segoe UI';c.fillText(z,mid,415);
  }
  poly(c,[[0,351],[960,351]],'#95adbf',2,[9,7]);
  if(r.predicted!=null){
    poly(c,[[r.predicted-30,458],[r.predicted+30,458]],'#165fc2',5);
    dial(c,r.predicted,461,13,'#145da8',4);
  }
  const path=r.trace||[];
  if(path.length){
    const p=path[path.length-1];
    c.lineCap='round';c.lineJoin='round';
    poly(c,path,'#ffffff',9);poly(c,path,'#126ac3',4.5);
    dial(c,...p,18,'#ffffff');dial(c,...p,18,'#13599f',3);
  }
  if(r.actual!=null)dial(c,r.actual,462,8,'#e17226');
  c.restore()
}
function alignment(pool,comparing,pad){
  const band=state.band,bar=$('alignment'),opt=d.optical;
  bar.hidden=!pool||comparing;
  if(bar.hidden)return;
  const ready=state.online&&!d.rolling&&!d.locked&&!!d.guide&&!!band;
  $('centerCue').disabled=!ready||!!d.held||pad?.phase!=='ready';
  $('goodRange').hidden=!ready;
  if(!ready){
    $('needle').hidden=true;
    bar.classList.remove('aligned');
    text('bandLabel',!d.guide&&d.blocked!=null&&state.online?names[d.blocked]+'挡路':'—');
    text('adjust','—');
    return;
  }
  const measured=d.build==='dc'?d.rod_angle:opt?.angle;
  const diff=measured==null?null:((Math.round(measured*10)-band.center+5400)%3600)-1800;
  const inside=diff!=null&&diff>=band.lo&&diff<=band.hi;
  const turn=diff==null?'缺少杆向':inside?'已对准':(diff<0?'顺时针 ':'逆时针 ')+(Math.abs(diff)/10).toFixed(1)+'°';
  const fmt=offset=>(((band.center+offset+3600)%3600)/10).toFixed(1)+'°';
  const ends=band.lo===band.hi?fmt(0):fmt(band.lo)+' – '+fmt(band.hi);
  text('bandLabel',band.pocket+' 号袋 · '+(band.bank?'一库':'直入')+'　'+ends+(band.lo===-30||band.hi===30?'（扫描范围内）':''));
  text('adjust',turn);
  const scale=Math.max(12,Math.abs(band.lo)*1.5,Math.abs(band.hi)*1.5);
  const percent=n=>Math.min(100,Math.max(0,50+50*n/scale))+'%';
  $('goodRange').style.left=percent(band.lo-.5);
  $('goodRange').style.right=percent(-band.hi-.5);
  $('needle').hidden=diff==null;
  $('needle').style.left=percent(diff??0);
  bar.classList.toggle('aligned',inside);
}
$('centerCue').onclick=()=>{
  const b=state?.band;
  if(!b||!d.guide||d.rolling||d.held||d.locked||controlsNow()?.phase!=='ready')return;
  turn((b.center+Math.trunc((b.lo+b.hi)/2)+3600)%3600);
};
function insight(){
  const scene=d.scene,photo=scene===3,pool=scene===0;
  const enhanced=['d7','d8','d9','da','db','dc'].includes(d.build);
  // The requested mode is stable across a failed optical solve.
  const aiming=pool&&enhanced&&!d.locked&&(state.direction??d.aiming),seen=d.optical;
  const comparing=pool&&d.show_map&&['d9','da','db','dc'].includes(d.build),intercept=scene===1,diagram=(pool&&!comparing)||intercept,r=state.online?(d.catch||{}):{};
  if(!intercept)finishedPlot='';
  const zone=i=>i?i+' 区':'—';
  const f=d.forecast,contact=f?.first,pot=contact!=null?f.pockets[contact+1]:0;
  const g=d.guide||d;
  const canUse=d.guide||((d.locked||!['d7','d8','d9','da','db','dc'].includes(d.build))&&d.plan_valid&&d.blocked==null);
  const valid=state.online && [!aiming&&!!canUse&&(d.table_ok||d.held),d.ray_valid,d.maze_ok,true][scene];
  $('strokeRow').hidden=!pool||!enhanced;
  const pad=padView(pool,intercept,comparing,aiming);
  alignment(pool,comparing,pad);
  if(!mapFresh())bagMap=null;
  $('bagKey').hidden=!bagMap;
  $('bagScan').hidden=!pool||comparing||state.fixture;
  $('bagScan').disabled=!state.online||d.locked||!d.balls_ok||!!d.held||!!d.rolling||!seen?.balls?.[d.selected];
  text('bagScan',bagMap?'收起分析':'分析六袋');
  if(intercept&&pad&&!r.landed)r.player=pad.z||null;
  const choices=d.options||[];
  $('choices').hidden=!pool||!enhanced;
  all('[data-option]').forEach((b,i)=>{
    const candidate=choices[i];
    b.disabled=!candidate||!state.online||!!d.held||!!d.locked||!!d.rolling;
    text('route'+i,candidate?names[d.selected||0]+' → '+candidate.pocket+' 号袋 · '+(candidate.bank?'一库':'直入'):'—');
    text('params'+i,candidate?candidate.angle.toFixed(1)+'°':'');
    const current=!!candidate&&!aiming&&d.option===i;
    b.classList.toggle('on',current);
    b.setAttribute('aria-pressed',String(current));
  });
  $('directions').hidden=!pool||!['d7','d8','d9','da','db','dc'].includes(d.build);
  $('chooseBall').hidden=aiming||!['d7','d8','d9','da','db','dc'].includes(d.build);
  $('choosePocket').hidden=aiming;
  $('ball').disabled=d.locked;
  for(const choice of $('ball').options)choice.disabled=Number(choice.value)>=(pad?.n??3);
  set('ball',d.selected||0);
  for(const b of all('[data-direction]')){
    b.disabled=d.locked;b.classList.toggle('on',+b.dataset.direction===Number(aiming));
  }
  const check=scene===2&&state.tablet?.maze;
  const result=!state.online?null:d.unreachable?-1:d.maze_ok?d.steps:null;
  const same=check&&result!==null&&result===check.steps&&check.walls===d.walls&&check.alternate===d.alternate;
  const routes=(steps,alt)=>steps==null?'—':steps<0?'不可达':alt?steps+' / '+alt:String(steps);
  const show=v=>valid?v:'—',fps=d.fps+' fps',age=(d.age_ms??0).toFixed(1)+' ms';
  const data=[
    aiming?['实测杆向',f?f.angle.toFixed(1)+'°':'—','首碰球',!f?'—':contact!=null?names[contact]:'未碰球',
       '目标球',!f||contact==null?'—':pot?pot+' 号袋':'停在台面',
       '白球',!f?'—':f.pockets[0]>0?f.pockets[0]+' 号袋':'停在台面']:
      ['建议角度',show(g.angle.toFixed(1)+'°'),'路线',show(g.bank?'一库':'直入'),'目标袋',show(g.pocket),'切角',show(g.cut.toFixed(1)+'°')],
    ['你选',zone(r.player),'FPGA 预判',zone(r.zone),'实际落区',zone(r.landed),'预测偏差',
       r.actual!=null&&r.predicted!=null?Math.abs(r.actual-r.predicted).toFixed(1)+' / 960':'—'],
    ['最短 / 备选',routes(result,d.alternate),'墙格',result!=null?d.walls:'—',
       '平板验路',check?routes(check.steps,check.alternate):'—','对照',!check||result===null?'—':same?'一致':check.walls!==d.walls?'墙格不同':'步数不同'],
    ['效果',d.view || d.show_map?'旁路':effects[d.variant],'边缘阈值',d.edge,'相机',fps,'帧龄',age]
  ][scene];
  ['la','angle','lp','power','lh','pocket','lc','cut'].forEach((k,i)=>text(k,data[i]));
  $('fixCue').hidden=!['db','dc'].includes(d.build);
  $('fixCue').disabled=!state.online||!!d.locked||!!d.rolling||d.input_words!=null||!!state.fixture;
  text('title',pool?'台球预测':['','拦截落点','迷宫路径','板端画面'][scene]);
  $('pool').hidden=!pool;
  $('copy').hidden=$('probability').hidden=$('records').hidden=!pool||aiming;
  $('plot').hidden=!diagram;
  $('catchKey').hidden=!intercept;
  if(intercept){
    plotCatch(r);
    const status=r.landed?(r.player===r.landed?'接住了':r.player?'漏接':'未选区')+' · 已结算':
        !d.table_ok?'四角未定位':pad?.phase==='rest'?'已暂停':r.zone?'预判已锁定':r.moving?'正在跟踪':'待发球';
    text('catchStatus',status);
    text('title',r.landed?'实际落在 '+r.landed+' 区':r.zone?'预判落在 '+r.zone+' 区':'八区拦截');
  }
  const box=diagram?$('small'):$('large');
  if($('mini').parentElement!==box)box.append($('mini'));
  const holder=diagram?$('sampling'):$('actions');
  if($('stream').parentElement!==holder)holder.append($('stream'));
  $('preview').hidden=!diagram;
  $('copy').disabled=!valid||!!d.held||!!d.rolling;
  $('lock').disabled=!valid || d.held || d.rolling || d.guide?.hardware===false || state.fixture || (pool && val('request')!==(d.request<6?d.request+1:0));
  $('lock').hidden=intercept||d.locked||aiming;$('live').hidden=!d.locked;
  text('lock',photo?'冻结画面':'锁定预测');text('live',photo?'恢复实时':'解除锁定');
  $('live').disabled=!state.online || state.fixture;
  for(const id of ['request','restore'])$(id).disabled=d.locked || !!d.rolling || !state.online || state.fixture;
  $('metrics').hidden=comparing;
  if(comparing){
    text('title','反光校正对比');
    for(const id of ['actions','choices','directions','pool','strokeRow','probability','records'])$(id).hidden=true;
  }else{
    $('actions').hidden=false;
    if(pool){plot();stats(state)}
  }
}
$('handoff').onclick=()=>send('handoff',d?.local?0:1);
function paintPanel(s){
  const live=s.online;
  $('port').className=live?'ok':'';text('port',s.fixture?'RTL 回放':live?s.port+' 已连接':'未连接');
  $('port').title=live?'':s.reason;
  if(!s.data?.build){
    $('copy').disabled=$('lock').disabled=true;
    return;
  }
  const oldScene=d?.scene;
  d=s.data;
  const local=!!d.local;
  $('handoff').hidden=d.build!=='dc'||s.fixture||!(d.sw&2);
  $('handoff').disabled=!live;
  text('handoff',local?'恢复协同':'交给板卡');
  $('pair').hidden=local;
  text('monoLink',!(d.sw&2)?'SW2 关闭 · 串口只读':d.linked?'正在交接，请等 LED3 熄灭':'串口只读 · 板载按键控制');
  document.querySelector('main').dataset.local=String(local);
  $('standalone').hidden=!local;
  if(local){
    bagMap=null;
    for(const b of all('header [data-scene]')){
      b.disabled=true;b.classList.toggle('on',Number(b.dataset.scene)===d.scene);
    }
    $('alignScene').hidden=true;text('pair','平板连接');
    text('fps',live?d.fps+' 帧/秒':'');
    text('monoScene',['台球','拦截','迷宫','图像处理'][d.scene]);
    text('monoTitle',d.linked?'等待板卡接管':'FPGA 独立运行');
    const coords=p=>p.join(' / '),valid=d.plan_valid;
    const details=[['相机测量帧时间戳',d.measurement],['上位机导入线段',d.imported],
      ['板卡命令心跳',d.linked?'有':'无'],['按键 K1 / K2 / K3 / K4',coords(d.presses)]];
    if(d.scene===0||d.scene===2)details.push(['定位点',d.objects.slice(4,8).filter(v=>v[2]>=9&&v[2]<=900).length+' / 4']);
    if(d.scene!==3)details.push(['板端效果',effects[d.variant]]);
    if(d.scene===0)details.push(['模式',d.sight?'看杆向':'推荐进袋'],['目标球',names[d.selected]],['白球坐标',valid?coords(d.cue):'—'],
      ['目标球坐标',valid?coords(d.target):'—'],['建议角度',valid?d.angle.toFixed(1)+'°':'—'],
      ['实测杆向',d.rod_angle!=null?d.rod_angle.toFixed(1)+'°':'—'],['目标袋',valid?d.pocket:'—'],['锁定',d.locked?'是':'否']);
    if(d.scene===1)details.push(['预测落点',d.ray_valid?d.end[0]:'—']);
    if(d.scene===2)details.push(['墙格',d.walls],['最短步数',d.unreachable?'不可达':d.maze_ok?d.steps:'—'],['备选步数',d.alternate??'—']);
    if(d.scene===3)details.push(['板端效果',effects[d.variant]]);
    const el=$('monoData');
    if(el.childElementCount!==details.length*2){
      el.replaceChildren();
      for(const pair of details)el.append(document.createElement('dt'),document.createElement('dd'));
    }
    details.flat().forEach((v,i)=>{el.children[i].textContent=live||!(i%2)?v:'—'});
    return;
  }
  if(s.picture && s.picture_id!==picture){picture=s.picture_id;loadFrame(s.picture,picture)}
  if(d.scene===3 && oldScene!==3)document.querySelector('[data-page=effects]').click();
  text('pictureLabel',s.stream==='fast'?'测量点':'板端画面');
  text('fps',live?d.fps+' 帧/秒':'');
  const fx=d.view || d.show_map?-1:d.variant;
  if(oldScene===undefined||d.build!==$('effects').dataset.version){
    $('effects').dataset.version=d.build;
    const titles=['d8','d9','da','db','dc'].includes(d.build)?['突出球色','黑底轮廓','原图描边','过曝提示']:['色阶分层','边缘提取','反白轮廓','亮度色谱'];
    [2,3,4,6].forEach((i,j)=>{effects[i]=titles[j];textFx(i,titles[j])});
  }
  function textFx(i,title){document.querySelector('[data-fx="'+i+'"]').textContent=title}
  const glow=d.show_map?3:d.correction?1:0;
  for(const [k,v] of Object.entries({scene:d.scene,fx,wb:d.wbmode,glare:glow})){
    for(const b of all('[data-'+k+']')){
      const active=+b.dataset[k]===v;b.classList.toggle('on',active);b.setAttribute('aria-pressed',active);
    }
  }
  const audit=d.input_words!=null;
  if(!audit){set('red',Math.max(128,Math.round(d.wb_r/4)*4));set('blue',Math.max(128,Math.round(d.wb_b/4)*4))}
  $('red').disabled=$('blue').disabled=audit;
  const ref=d.reference&&d.scene===0&&s.online,canCompare=['d9','da','db','dc'].includes(d.build)&&ref&&!d.black_page;
  document.querySelector('[data-glare="3"]').disabled=!canCompare;
  document.querySelector('[data-glare="2"]').disabled=d.scene!==0||!s.online||d.locked||d.sampling;
  text('darkStatus',!s.online?'未连接':!d.correction?'已关闭':d.sampling?'采样中':ref?'已采样':'待采样');
  $('compareKey').hidden=!d.show_map||!canCompare;
  text('corrected',ref&&d.corrected_tiles!=null?String(d.corrected_tiles)+(d.corrected_tiles===1023?'+':''):'—');
  text('calStep',!s.online?'请连接板卡':d.scene!==0?'切换到台球后采样':d.locked?'解除锁定后再采样':
      !d.correction?(ref?'已保留采样，点「开启校正」可恢复':'开启校正后采样'):
      !d.table_ok?'请让四个粉色定位点同时入镜':
      d.black_page?(ref?'采样完成，可以返回球台':'正在测量环境反光'):
      !ref?(s.tablet?.online?'平板保持静止，点「重新采样」':'在平板点「反光校准」，保持静止'):
      d.show_map?'左侧原图，右侧已校正':d.corrected_tiles===0?'反光较弱，画面变化很小':
      ['d9','da','db','dc'].includes(d.build)?'点「左右对比」查看校正效果':'已应用校正');
  text('dots',d.objects.slice(4).filter((_,i)=>(d.mask>>(4+i))&1).length+' / 4');
  text('glareCount',ref?d.hot_tiles+(d.hot_tiles===255?'+':''):'—');
  set('request',d.request<6?d.request+1:0);set('stream',s.stream);set('sigma',s.sigma??1.25);
  set('curve',(d.grade>>2)&3);set('nr',d.grade&3);
  set('lift',d.brightness);set('sat',d.saturation);set('contrast',d.contrast);
  set('floor',d.threshold);set('radius',d.radius);set('edge',d.edge);
  set('view',d.view);set('ui',d.ui);
  if(performance.now()>=dirtyUntil){
    $('sharp').checked=!!(d.grade&16);$('freeze').checked=!!(d.grade&32);
    $('audit').checked=audit;$('assist').checked=s.assist;$('split').checked=d.split;
  }
  if(!$('system').hidden){
    $('sw').replaceChildren();
    ['提亮','协同','叠加','诊断'].forEach((label,i)=>{
      const a=document.createElement('span'),on=i===3?!(d.sw&8):!!(d.sw>>i&1);
      a.className=on?'ok':'';a.textContent='SW'+(i+1)+' '+label;$('sw').append(a);
    });
    $('detail').replaceChildren();
    const info=[['固件',d.build.toUpperCase()],['显示帧',d.frame],['相机新帧',d.unique],['链路状态',d.seen],
      ['曝光 / 增益',d.exposure+' / '+d.gain],['接收包 / CRC 错误',s.rx+' / '+s.crc],
      ['K1–K4 次数',d.presses.join(' / ')],['像素 / 超时错误',d.errors+' / '+d.late],
      ['读空 / 写满',d.read_empty+' / '+d.write_full],['不完整帧',d.incomplete]];
    if(audit)info.push(['输入字数',d.input_words],['FIFO 峰值',d.peak_fifo],['阻塞字数',d.blocked_words],['帧长错误',d.wrong_size]);
    for(const [k,v] of info){const a=document.createElement('dt'),b=document.createElement('dd');a.textContent=k;b.textContent=v;$('detail').append(a,b)}
  }
  const tabletScene=s.tablet?.scene;
  $('alignScene').hidden=!Number.isInteger(tabletScene)||tabletScene===d.scene||d.scene===3;
  if(!$('alignScene').hidden)text('alignScene','切到'+['台球','拦截','迷宫'][tabletScene]);
  text('pair',s.tablet?.online?(s.tablet.mu===d.friction&&s.tablet.controls?.synced!==false?'平板已同步':'同步中'):s.tablet?'平板未连接':'连接平板');
  text('pairState',s.tablet?.online?'平板已连接':'未连接');
  preview();insight();
}
async function poll(){
  try{
    const res=await fetch('/state?picture='+picture,{cache:'no-store',signal:AbortSignal.timeout(1600)});
    state=await res.json();paintPanel(state);
  }catch(e){
    text('port','已断开');$('port').className='';text('fps','');text('pair','连接平板');picture=0;
    if(state && d){state.online=false;if(!d.local)insight()}
  }
  setTimeout(poll,document.hidden?700:120)
}
plot();poll();
if(new URLSearchParams(location.search).get('pair')==='1'){
  history.replaceState(null,'','/');
  pairing();
}
