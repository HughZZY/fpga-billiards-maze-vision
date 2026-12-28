// Loaded only in the explicitly paired page. No positions or trajectories.
(()=>{
  const status=document.createElement('button');
  document.querySelector('.tools').prepend(status);
  let ticket=null,pending=null,enabled=true,seq=0,timeout,acked=0,rev=-1,previous={},online=false;
  function mark(label,active){
    status.textContent=label;status.style.color=active?'var(--lime)':'';
    online=active;
    if(!active){ticket=null;window.tableLink.optics=null;window.tableLink.scene=null}
  }
  window.tableLink={
    begin(shot){shot.ticket=ticket},
    finish(shot,pockets){
      if(shot.ticket && enabled)pending={ticket:shot.ticket,angle:shot.a,power:shot.p,mu:shot.mu,pockets};
    }
  };
  function phase(){
    if(mode===1)return run.done?'landed':!run.started?'idle':run.paused?'rest':'flight';
    if(mode===2)return path===null?'maze':'path';
    return blackPage?'dark':game.phase==='roll'?(paused?'halt':'roll'):game.phase==='done'?'clear':'ready';
  }
  function read(){
    return {s:mode,a:Math.round(angle()*10),p:power(),n:+$('count').value,
      mu:Table.friction,
      v:+$('speed').value,z:mode===1?run.pick||0:0};
  }
  const stampNow=()=>mode===1?run.id:mode===0?strokes*16+rack:0;
  function apply(p,sent,when,stamp){
    const now=read(),before=phase(),next={...sent};
    const same=k=>now[k]===sent[k];
    const moved=Object.keys(now).some(k=>!same(k));
    if(before!==when||stampNow()!==stamp||!same('s'))return;
    const playing=['roll','halt','flight','rest','dark'].includes(before);
    if(!playing&&p.s>=0&&p.s<3&&p.s!==mode){
      choose(p.s);previous=read();return;
    }
    function patch(k,fn){
      if(!Number.isInteger(p[k])||!same(k))return;
      const id=({a:'angle',p:'power'})[k];
      if(id&&document.activeElement===$(id)&&(!$(id).value.trim()||
         (k==='p'&&sent.p<1)))return;
      if(p[k]!==sent[k])fn(p[k]);
      next[k]=p[k];
    }
    if(mode===0&&!playing){
      patch('n',v=>{$('count').value=v;arrange()});
      if(game.phase==='setup'){
        patch('a',v=>editAngle(v/10));
        patch('p',editPower);
      }
    }else if(mode===1){
      if(!run.started||run.done)patch('v',v=>{$('speed').value=v;$('speed').onchange()});
      if(!run.done&&!run.locked)patch('z',v=>chooseZone(v||null));
    }
    const job=p.action;
    if(job&&job.id>acked&&job.stamp===stampNow()&&job.phase===phase()&&!moved){
      acked=job.id;
      if(job.name==='play')play();
      if(job.name==='reset')$('resetBtn').click();
      if(job.name==='shuffle')swap();
      if(job.name==='replay'&&prior&&mode===0&&game.phase!=='roll')shoot(true);
      previous=read();
    }else previous=next;
  }
  async function exchange(){
    if(!enabled)return;
    const version=seq,batch=pending,controller=new AbortController(),sent=read(),when=phase(),stamp=stampNow();
    const alarm=setTimeout(()=>controller.abort(),1200),edit={};
    for(const k of Object.keys(sent)){
      if(rev<0||sent[k]===previous[k])continue;
      if(k==='a'&&!/^(?:\d{1,3}([.,，。]\d?)?|[.,，。]\d)$/.test($('angle').value.trim()))continue;
      edit[k]=sent[k];
    }
    const pad={rev,edit,stamp,phase:when,ack:acked,replay:!!prior,locked:mode===1&&run.locked,
               a:sent.a,n:sent.n,v:sent.v,z:sent.z};
    try{
      const res=await fetch('./sync',{method:'POST',cache:'no-store',signal:controller.signal,
        headers:{'X-Tablet':'1','Content-Type':'application/json'},
        body:JSON.stringify({scene:mode,mu:sent.mu,shot:batch,pad,
          maze:mode===2&&path!==null?{steps:path.length-1,alternate:otherPath.length?otherPath.length-1:null,walls:wall.reduce((a,b)=>a+b,0)}:null,
          power:mode===0&&!blackPage?sent.p:null,rolling:mode===0&&game.phase==='roll',
          catch:mode===1&&run.started?{id:run.id,done:run.done,...(run.done?{landed:run.x,pick:run.pick}:{})}:null})});
      if(!res.ok)throw Error();
      const data=await res.json();
      if(version!==seq)return;
      if(data.local){
        ticket=pending=null;rev=-1;previous={};mark('板端独立',true);return;
      }
      if(!data.pad||data.mu!==Table.friction)throw Error();
      if(pending===batch)pending=null;
      ticket=data.ticket;rev=data.pad.rev;
      apply(data.pad,sent,when,stamp);
      window.tableLink.scene=data.scene;window.tableLink.optics=data.optics;
      if(data.optics?.calibrate&&mode===0&&!blackPage&&game.phase==='setup')toggleDark();
      if(blackPage)checkCalibration(data);
      if(mode===1&&run.done&&run.id===stamp&&data.catch!=null&&run.board!==data.catch){
        run.board=data.catch;showOutcome();render();
      }
      mark(ticket?'已锁定':data.scene!==mode&&data.scene<3?'同步中':'已同步',true);
    }catch{
      if(version===seq){mark('重连中',false);if(mode===0&&game.phase==='setup')render()}
    }finally{
      clearTimeout(alarm);
      if(version===seq&&enabled)timeout=setTimeout(exchange,online?70:1000);
    }
  }
  status.onclick=()=>{
    seq++;rev=-1;enabled=!enabled;clearTimeout(timeout);pending=null;previous={};
    mark(enabled?'连接中':'手动',false);if(enabled)exchange();
  };
  mark('连接中',false);exchange();
})();
