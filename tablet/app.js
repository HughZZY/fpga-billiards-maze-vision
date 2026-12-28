'use strict';
const sets=[[240,325,600,201],[725,340,405,179],[460,383,479,181],[226,168,543,283],[741,112,240,281],[392,82,479,288],[207,195,630,158],[615,368,300,180]];
let strokes=0,rack=0,place=sets[rack].slice(),game=Table.layout(...place),paused=false,slow=false,prior=null,carry=0,lastClock=0;
const controls=[$('billiard'),$('catcher'),$('labyrinth')];
function hint(t,tone=''){$('hint').textContent=t;$('hint').dataset.tone=tone}
function angle(){return Number($('angle').value.replace('，','.').replace(',','.').replace('。','.'))||0}
function power(){return Number($('power').value)||0}
function normalize(a){return ((Math.round(a*10)%3600+3600)%3600)/10}
function editAngle(a){$('angle').value=normalize(a).toFixed(1);render()}
function editPower(p){$('power').value=$('slide').value=clamp(Math.round(p),1,100);render()}
function setAction(label){$('action').textContent=label}
function fireLabel(){
  if(mode===0)setAction(game.phase==='roll'?(paused?'继续':'暂停'):game.phase==='done'?'下一局':'出杆');
  if(mode===1)setAction(!run.started?'发球':run.done?'下一球':run.paused?'继续':'暂停');
  if(mode===2)setAction(path===null?'验路':'隐藏');
}
function poolState(){
  let setup=game.phase==='setup';
  $('rotate').setAttribute('aria-disabled',String(!setup||blackPage));
  $('count').disabled=game.phase==='roll';
  $('dark').disabled=!setup;
  controls[0].querySelectorAll('input,button,select').forEach(e=>e.disabled=!setup);
  $('replay').hidden=!prior || game.phase==='roll';
  if(game.phase==='roll'){
    hint((slow?'慢放 ¼ · ':'')+'第 '+strokes+' 杆　'+prior.a.toFixed(1)+'°　力度 '+prior.p+(paused?'　已暂停':''));
  }else if(prior?.result)hint(prior.result,prior.tone);
  else hint('');
  fireLabel();render();
}
function finishShot(){
  const [white,...targets]=game.balls;
  const sunk=targets.map((b,i)=>b.sunk>0?['橙','黄','蓝'][i]+'球进 '+b.sunk+' 号袋':'').filter(Boolean);
  const ok=sunk.length && (!prior.expected || targets.some(b=>b.sunk===prior.expected));
  let msg=sunk.length?sunk.join(' · '):game.touch?'未进袋':'未碰球';
  if(prior.expected)msg+=' · '+(ok?'命中':'未命中');
  if(white.sunk)msg+=targets.every(b=>b.sunk)?' · 白球落袋犯规':' · 白球落袋，已补球';
  prior.result='第 '+strokes+' 杆 · '+msg;
  prior.tone=white.sunk?'bad':ok?'good':'';
  if(!slow)window.tableLink?.finish(prior,targets.map(b=>Math.max(0,b.sunk)));
  const next=Table.nextShot(game);
  if(next){
    place=next;game=Table.layout(...next);
    $('expect').value='0';
  }
  slow=paused=false;carry=0;drag=null;
  poolState();
}
function restore(fresh=false){
  game=Table.layout(...place);paused=slow=false;carry=0;
  if(fresh){strokes=0;prior=null;$('expect').value='0'}
  poolState();
}
function shoot(replay=false){
  if(!replay && game.phase==='roll'){paused=!paused;poolState();return}
  if(!replay && game.phase==='done'){swap();return}
  if(replay){
    place=prior.place.slice();restore();editAngle(prior.a);editPower(prior.p);$('expect').value=prior.expected;
  }
  const raw=$('angle').value.trim().replace(/[，。,]/g,'.');
  if(!/^(?:\d{1,3}(\.\d?)?|\.\d)$/.test(raw) || angle()<0 || angle()>=360){
    hint('角度范围 0.0° 至 359.9°，最多一位小数','bad');$('angle').focus();return;
  }
  if(!/^\d{1,3}$/.test($('power').value) || power()<1 || power()>100){
    hint('力度请填 1 至 100 的整数','bad');$('power').focus();return;
  }
  editAngle(angle());editPower(power());
  prior={a:angle(),p:power(),mu:Table.friction,place:place.slice(),expected:Number($('expect').value)};
  if(!Table.strike(game,prior.a,prior.p))return;
  if(!replay){strokes++;window.tableLink?.begin(prior)}
  drag=null;paused=false;slow=replay;carry=0;lastClock=performance.now();poolState();
}
// Eight equal catch zones. Only the actual sampled path is drawn here.
// No landing solver or device commands run on the tablet.
let run,wins=0,attempts=0,streak=0;
const zoneAt=x=>1+clamp(Math.floor(x/120),0,7);
for(let i=1;i<=8;i++){
  const b=document.createElement('button');
  b.textContent=i;b.setAttribute('aria-label','选 '+i+' 区');
  b.onclick=()=>chooseZone(i);$('zones').append(b);
}
function resetCatch(){
  const x=150+Math.round(Math.random()*660),y=70+Math.round(Math.random()*50);
  const side=x>480?1:-1,slope=1.05+Math.random()*1.04;
  const dy=Number($('speed').value)/Math.hypot(slope,1);
  run={id:Math.floor(Math.random()*2147483647),x,y,vx:dy*slope*side,vy:dy,started:false,done:false,
    locked:false,paused:false,pick:null,board:null,track:[[x,y]],banks:[],age:0};
  hint('发球后，点 1–8 区接球。越过虚线后锁定。');
  updateCatch();render();
}
function chooseZone(i){
  if(mode!==1||run.done||run.locked)return;
  run.pick=i;hint(i?'已选 '+i+' 区 · 过虚线前可以改选':'点下方数字接球');
  updateCatch();render();
}
function updateCatch(){
  $('score').textContent='接住 '+wins+'/'+attempts+(streak>=2?' · 连中 '+streak:'');
  $('speed').disabled=run.started&&!run.done;
  [...$('zones').children].forEach((el,i)=>{
    const picked=run.pick===i+1;
    el.classList.toggle('choice',picked);el.setAttribute('aria-pressed',picked);
    el.classList.toggle('landed',run.done&&run.landed===i+1);
    el.disabled=run.locked||run.done;
  });
  fireLabel();
}
function startCatch(){
  if(run.done)resetCatch();
  if(!run.started){run.started=true;lastClock=performance.now()}
  else run.paused=!run.paused;
  hint(run.paused?'已暂停':run.locked?'已锁定':run.pick?'已选 '+run.pick+' 区 · 过虚线前可以改选':'看反弹方向，点下方数字接球');
  updateCatch();render();
}
function showOutcome(){
  const match=run.pick===run.landed;
  const who=run.pick?'你选 '+run.pick+' 区':'未选区';
  hint((match?'接住了！':'漏接')+'　'+who+'　实际 '+run.landed+' 区'+
    (run.board?'　FPGA '+run.board+' 区':''),match?'good':'bad');
}
function stepCatch(dt){
  const a=run;
  const t=Math.min(dt,(462-a.y)/a.vy);
  a.x+=a.vx*t;a.y+=a.vy*t;a.age+=t;
  if(a.x<18||a.x>942){
    const bound=a.x<18?18:942;
    const p=[bound,a.y-a.vy*(a.x-bound)/a.vx];
    a.track.push(p);a.banks.push([...p,a.age]);a.x=2*bound-a.x;a.vx*=-1;
  }
  if(!a.locked&&a.y>=351){
    a.locked=true;hint(a.pick?'锁定 '+a.pick+' 区':'未选区，等球落地');updateCatch();
  }
  if(a.y>=462-1e-6){
    a.y=462;a.done=true;a.landed=zoneAt(a.x);attempts++;
    if(a.pick===a.landed){wins++;streak++}else streak=0;
    showOutcome();updateCatch();
  }
}
function drawCatch(){
  const a=run,mid=a.pick*120-60;
  if(a.pick){
    const glow=ramp(g.createLinearGradient(0,300,0,480),'#24e98500','#24e98537');
    box(mid-58,300,116,179,3,glow);
    box(mid-52,459,104,12,6,'#2ced62');
  }
  if(a.done){
    const cx=120*a.landed-60;
    box(cx-55,376,110,78,12,a.landed===a.pick?'#126157':'#662e0d');
  }
  for(let i=1;i<=8;i++){
    const yes=a.done&&a.landed===i;
    stamp(i,120*i-60,417,'bold 38px Segoe UI, sans-serif',yes?'#ffab32':i===a.pick?'#30e981':'#4586a2');
  }
  g.save();g.lineJoin='round';g.lineCap='round';
  g.beginPath();for(const [x,y] of a.track)g.lineTo(x,y);g.lineTo(a.x,a.y);
  for(const [w,c] of [[14,'#1eb8ff14'],[6,'#1eb8ff35'],[2.8,'#3bb3dd']]){
    g.lineWidth=w;g.strokeStyle=c;g.stroke();
  }
  for(const [x,y,when] of a.banks){
    const age=a.age-when;
    circle(x,y,7,'#efac52',3);
    if(age<.35){g.globalAlpha=1-age/.35;circle(x,y,9+age*86,'#efac52',2);g.globalAlpha=1}
  }
  if(!a.started){
    const v=Math.hypot(a.vx,a.vy),u=a.vx/v,t=a.vy/v;
    const x=a.x+67*u,y=a.y+67*t;
    line(a.x,a.y,x,y,'#50b0ce',3);
    for(const s of [-1,1])line(x,y,x-11*u+7*s*t,y-11*t-7*s*u,'#50b0ce',3);
  }
  if(a.done)circle(a.x,a.y,25,a.landed===a.pick?'#26d78d':'#ff9f46',3);
  g.restore();
  // Warm neutral fill keeps the full disk visible to the camera's white mask.
  circle(a.x,a.y,18,'#ffe1d6');circle(a.x-5,a.y-6,4,'#fff6f0');
}
// Editable 19 x 9 maze. Cell (i,j) is centered at (48*i+48,48*j+48).
const COL=19,ROW=9,N=COL*ROW;
let wall,source,target,tool='wall',path=null,otherPath=[],branch=[],traceCount=0;
const changes=[];
let initialMaze=null;
function snapshotMaze(){return {wall:wall.slice(),source,target}}
function rememberMaze(){
  changes.push(snapshotMaze());
  if(changes.length>32)changes.shift();
}
function recallMaze(s){
  if(!s)return;
  wall=s.wall.slice();source=s.source;target=s.target;resetMaze();
}
function neighbors(i,step=1){
  const a=[];
  if(i%COL>=step)a.push(i-step);if(i%COL<COL-step)a.push(i+step);
  if(i>=step*COL)a.push(i-step*COL);if(i<N-step*COL)a.push(i+step*COL);return a;
}
function openingMaze(){
  wall=new Uint8Array(N);source=4*COL+1;target=4*COL+17;
  for(let r=2;r<=6;r++)wall[r*COL+9]=1;
  initialMaze=snapshotMaze();changes.length=0;resetMaze();
}
function makeMaze(){
  wall=new Uint8Array(N).fill(1);wall[0]=0;
  const stack=[0];source=0;target=N-1;
  while(stack.length){
    const i=stack[stack.length-1],n=neighbors(i,2).filter(j=>wall[j]);
    if(!n.length){stack.pop();continue}
    const j=n[Math.floor(Math.random()*n.length)];wall[j]=wall[(i+j)/2]=0;stack.push(j);
  }
  for(let k=0;k<9;k++)wall[Math.floor(Math.random()*N)]=0;
  initialMaze=snapshotMaze();changes.length=0;resetMaze();
}
function resetMaze(){
  path=null;otherPath=[];branch=[];traceCount=0;$('undoMaze').disabled=!changes.length;
  hint('白球起点 · 橙球终点　墙格 '+wall.reduce((a,b)=>a+b,0));fireLabel();render();
}
function verifyPath(){
  if(path!==null){resetMaze();return}
  const result=mazeRoutes(wall,source,target,neighbors);
  path=result.main;otherPath=result.other;branch=result.branch;
  if(path.length){
    const extra=otherPath.length?' · 备选 '+(otherPath.length-1)+' 步':' · 唯一路线';
    hint('最短 '+(path.length-1)+' 步'+extra,'good');
  }else hint('终点不可达','bad');
  traceCount=0;fireLabel();render();
}
function center(i){return [48*(i%COL+1),48*(Math.floor(i/COL)+1)]}
function drawMaze(){
  for(let i=0;i<N;i++){
    const [x,y]=center(i);
    if(wall[i]){
      box(x-22,y-22,44,44,6,'#2a479a');box(x-22,y-22,44,40,6,'#4264dd');
      line(x-16,y-19,x+16,y-19,'#607ced',2);
    }else circle(x,y,2,'#344558');
  }
  if(path && path.length){
    // Keep red below green and blue near/below green. Warm strokes can
    // look like a second orange endpoint to the camera.
    const stroke=(list,color,offset=0)=>{
      g.beginPath();
      for(let i=0;i<Math.min(list.length,Math.ceil(traceCount-offset));i++)g.lineTo(...center(list[i]));
      g.lineWidth=7;g.lineJoin='round';g.strokeStyle=color;g.stroke();
    };
    if(branch.length)stroke(branch,'#69ae32',path.indexOf(branch[0]));
    stroke(path,'#24978c');
    // Keep the camera's three centre samples clear even during verification.
    for(const i of [...path,...branch])if(i!==source&&i!==target)circle(...center(i),7,'#122534');
  }
  for(let i of [source,target]){
    const [x,y]=center(i);
    circle(x,y,21,'#09151e');circle(x,y,19,i===target?colours[1]:'#ffe9d9');
  }
}
function choose(n){
  if(n===mode&&controls[mode]&&!controls[mode].hidden&&(mode===1&&run||mode===0&&game.phase==='roll'))return;
  if((mode===1&&run?.started&&!run.done)||(mode===0&&game.phase==='roll')){
    hint('本轮进行中，结束或复位后可切换');return;
  }
  if(blackPage)toggleDark();$('dark').hidden=n!==0;
  mode=n;drag=null;$('rotate').hidden=n!==0;$('ballBox').hidden=n!==0;
  document.querySelectorAll('nav button').forEach(b=>{const active=Number(b.dataset.mode)===mode;b.classList.toggle('on',active);b.setAttribute('aria-pressed',active)});
  controls.forEach((el,i)=>el.hidden=i!==mode);
  $('replay').hidden=true;prepare();
  if(mode===0){if(game.phase==='roll')paused=true;poolState()}
  if(mode===1)resetCatch();
  if(mode===2){if(!wall)openingMaze();else resetMaze()}
}
let calibrationTimer,calibrationStart=0;
function endCalibration(message,ok=false){
  if(!blackPage)return;
  toggleDark();hint(message,ok?'good':'');
}
function checkCalibration(data){
  if(!blackPage||!data.optics)return;
  const s=data.optics;
  if(data.scene!==0)return endCalibration('请先把上位机切到台球');
  if(!s.correction)return endCalibration('上位机校正已关，开启后再采样');
  if(!s.table_ok)hint('四角需同时入镜 · 稍后自动返回');
  else if(s.black_page&&s.reference&&performance.now()-calibrationStart>750)
    endCalibration('已采样 · 在上位机点「左右对比」查看效果',true);
  else hint('黑底用于测量反光 · 请保持平板不动');
}
function toggleDark(){
  if(mode!==0 || game.phase!=='setup')return;
  blackPage=!blackPage;drag=null;
  $('dark').classList.toggle('on',blackPage);
  $('dark').querySelector('span').textContent=blackPage?'返回球台':'反光校准';
  $('dark').setAttribute('aria-pressed',blackPage);
  $('rotate').setAttribute('aria-disabled',String(blackPage));
  $('fire').disabled=blackPage;$('side').style.visibility=blackPage?'hidden':'visible';
  controls[0].querySelectorAll('input,button,select').forEach(el=>el.disabled=blackPage);
  clearTimeout(calibrationTimer);
  if(blackPage){
    calibrationStart=performance.now();
    hint('黑底用于测量反光 · 保持不动，4 秒后返回');render();
    calibrationTimer=setTimeout(()=>endCalibration(window.tableLink?.optics?
       '未收到采样确认，请查看上位机校准状态':'黑底展示结束 · 采样结果请看上位机'),4000);
  }else poolState();
}
$('dark').onclick=toggleDark;
function arrange(){
  place=sets[rack].slice();
  for(const [x,y] of [[325,135],[690,345],[480,235],[160,325],[820,130]]){
    if(place.length>=2*(1+Number($('count').value)))break;
    if(place.every((k,i)=>i%2 || Math.hypot(k-x,place[i+1]-y)>100))place.push(x,y);
  }
  restore(true);
}
$('count').onchange=arrange;
function swap(){
  if(mode===0){rack=(rack+1)%sets.length;arrange()}
  if(mode===1)resetCatch()
  if(mode===2)makeMaze();
}
function play(){
  if(blackPage)return;
  if(mode===0)shoot();else if(mode===1)startCatch();else verifyPath();
}
function point(e){
  const r=view.getBoundingClientRect();
  return [(e.clientX-r.left)*1000/r.width-20,(e.clientY-r.top)*520/r.height-20];
}
function movePointer(e,first=false){
  if(!drag || e.pointerId!==drag.id)return;
  let [x,y]=point(e);
  if(mode===0 && game.phase==='setup'){
    if(drag.ball>=0){
      const i=drag.ball;
      x=clamp(Math.round(x-drag.dx),48,912);y=clamp(Math.round(y-drag.dy),48,432);
      if(game.balls.some((b,j)=>j!==i&&!b.sunk&&Math.hypot(b.x-x,b.y-y)<37) || pockets.some(([u,v])=>Math.hypot(x-u,y-v)<31))return;
      place[i*2]=x;place[i*2+1]=y;game=Table.layout(...place);prior=null;strokes=0;$('replay').hidden=true;
      hint(['白球','橙球','黄球','蓝球'][i]+'　X '+x+'　Y '+y+'　·　松开后等待预测');
    }else editAngle(Math.atan2(y-place[1],x-place[0])*180/Math.PI);
  }else if(mode===1 && !run.done){
    chooseZone(zoneAt(x));
  }else if(mode===2){
    const c=Math.floor((x-24)/48),r=Math.floor((y-24)/48);
    if(c<0||c>=COL||r<0||r>=ROW)return;
    const i=c+COL*r;
    if(!drag.saved){rememberMaze();drag.saved=true}
    if(tool==='wall'){
      if(first || drag.value===undefined)drag.value=1-wall[i];
      // A fast drag can skip several pointer events. Connect the crossed
      // cells so even a one-stroke wall cannot leak through a missing tile.
      let pc=drag.col??c,pr=drag.row??r;
      const span=Math.max(1,Math.abs(c-pc),Math.abs(r-pr));
      for(let j=0;j<=span;j++){
        const k=Math.round(pc+(c-pc)*j/span)+COL*Math.round(pr+(r-pr)*j/span);
        if(k!==target && k!==source)wall[k]=drag.value;
      }
      drag.col=c;drag.row=r;
    }else if(tool==='start' && i!==target){source=i;wall[i]=0}
    else if(tool==='goal' && i!==source){target=i;wall[i]=0}
    resetMaze();
  }
  render();
}
view.onpointerdown=e=>{
  if(!e.isPrimary || e.button!==0)return;
  if(blackPage){toggleDark();return}
  if(mode===0 && game.phase!=='setup')return;
  view.setPointerCapture(e.pointerId);drag={id:e.pointerId};
  if(mode===0){
    const [x,y]=point(e);
    drag.ball=game.balls.findIndex(p=>!p.sunk && Math.hypot(x-p.x,y-p.y)<32);
    if(drag.ball>=0){drag.dx=x-place[drag.ball*2];drag.dy=y-place[drag.ball*2+1]}
  }
  movePointer(e,true);
};
view.onpointermove=e=>movePointer(e);
view.onpointerup=view.onpointercancel=e=>{
  if(drag && drag.id===e.pointerId){drag=null;if(mode===0 && game.phase==='setup')poolState()}
};
document.querySelectorAll('[data-adjust]').forEach(b=>b.onclick=()=>editAngle(angle()+Number(b.dataset.adjust)/10));
document.querySelectorAll('[data-mode]').forEach(b=>b.onclick=()=>choose(Number(b.dataset.mode)));
document.querySelectorAll('[data-tool]').forEach(b=>b.onclick=()=>{
  document.querySelectorAll('[data-tool]').forEach(k=>k.classList.toggle('on',k===b));tool=b.dataset.tool;
});
for(let id of ['power','angle'])$(id).onfocus=()=>$(id).select();
$('angle').oninput=render;
// Relative motion avoids a jump on touch-down. A short movement gives
// fine control and a quick swipe turns the cue through a large angle.
const dial=$('rotate');
let rotating=null;
function canTurn(){return mode===0 && game.phase==='setup' && !blackPage}
$('turnUp').onclick=()=>{if(canTurn())editAngle(angle()+.1)};
$('turnDown').onclick=()=>{if(canTurn())editAngle(angle()-.1)};
dial.onkeydown=e=>{
  if(!canTurn()||!['ArrowUp','ArrowDown'].includes(e.key))return;
  e.preventDefault();editAngle(angle()+(e.key==='ArrowUp'?.1:-.1))
};
dial.onpointerdown=e=>{
  if(!canTurn()||!e.isPrimary || e.target.closest('button'))return;
  dial.setPointerCapture(e.pointerId);
  rotating={id:e.pointerId,y:e.clientY,a:angle()};
};
dial.onpointermove=e=>{
  if(!canTurn()||!rotating||rotating.id!==e.pointerId)return;
  const dy=rotating.y-e.clientY;
  rotating.a+=dy*(Math.abs(dy)<2?.08:Math.abs(dy)<5?.26:.9);
  rotating.y=e.clientY;editAngle(rotating.a);
};
dial.onpointerup=dial.onpointercancel=dial.onlostpointercapture=()=>{rotating=null};
dial.addEventListener('wheel',e=>{
  if(!canTurn())return;e.preventDefault();editAngle(angle()-Math.sign(e.deltaY)*(e.shiftKey?1:.1));
},{passive:false});
$('power').oninput=()=>{$('slide').value=clamp(power(),1,100);render()};
$('slide').oninput=()=>editPower(Number($('slide').value));
$('fire').onclick=play;$('shuffle').onclick=swap;$('replay').onclick=()=>shoot(true);
$('resetBtn').onclick=()=>{
  if(mode===0){
    if(prior){place=prior.place.slice();$('expect').value=prior.expected;prior=null;strokes=Math.max(0,strokes-1)}
    restore();
  }else if(mode===1)resetCatch();else{rememberMaze();recallMaze(initialMaze)}
};
$('speed').onchange=()=>{
  if(run.started)return;
  const ratio=Number($('speed').value)/Math.hypot(run.vx,run.vy);
  run.vx*=ratio;run.vy*=ratio;render();
};
$('clear').onclick=()=>{rememberMaze();wall.fill(0);resetMaze()};
$('undoMaze').onclick=()=>recallMaze(changes.pop());
document.addEventListener('keydown',e=>{
  if(mode===1&&/^[1-8]$/.test(e.key)){chooseZone(Number(e.key));return}
  if(['INPUT','SELECT','BUTTON'].includes(e.target.tagName))return;
  if(e.code==='Space' && !e.repeat){e.preventDefault();play()}
});
document.addEventListener('visibilitychange',()=>{
  if(!document.hidden)return;
  if(mode===0 && game.phase==='roll'){paused=true;poolState()}
  if(mode===1 && run.started && !run.done){run.paused=true;updateCatch()}
});
function tick(now){
  const dt=Math.min(.08,Math.max(0,(now-lastClock)*.001));lastClock=now;
    if(mode===0 && game.phase==='roll' && !paused){
      carry+=dt*(slow?.25:1);
      while(carry>=Table.dt){Table.step(game);carry-=Table.dt}
      if(game.phase==='done')finishShot();else render();
    }
    if(mode===1 && run.started && !run.paused && !run.done){
      let n=Math.ceil(dt*240);for(let i=0;i<n && !run.done;i++)stepCatch(dt/n);render();
    }
    if(mode===2 && path && traceCount<Math.max(path.length,otherPath.length)){traceCount+=dt*28;render()}
  requestAnimationFrame(tick);
}
if('ResizeObserver' in window)new ResizeObserver(sizeView).observe($('stage'));
window.addEventListener('resize',sizeView);
sizeView();choose(0);requestAnimationFrame(tick);
