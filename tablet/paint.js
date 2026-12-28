// Drawing never modifies the simulation. The four fiducials and masks are part
// of the optical interface. Inactive decoration stays below the white clip.
const $=id=>document.getElementById(id),{R,clamp,pockets}=Table;
const view=$('scene'),ctx=view.getContext('2d',{alpha:false}),back=document.createElement('canvas');
let g=ctx,mode=0,drag=null,blackPage=false;
function sizeView(){
  const rect=$('stage').getBoundingClientRect(),scale=Math.min(rect.width/1000,rect.height/520);
  view.style.width=scale*1000+'px';view.style.height=scale*520+'px';
}
function stamp(text,x,y,font,color,align='center'){
  g.font=font;g.textAlign=align;g.textBaseline='middle';g.fillStyle=color;g.fillText(text,x,y);
}
function box(x,y,w,h,r,color){
  g.beginPath();
  if(g.roundRect)g.roundRect(x,y,w,h,r);
  else {g.moveTo(x+r,y);g.arcTo(x+w,y,x+w,y+h,r);g.arcTo(x+w,y+h,x,y+h,r);g.arcTo(x,y+h,x,y,r);g.arcTo(x,y,x+w,y,r)}
  g.closePath();g.fillStyle=color;g.fill();
}
function circle(x,y,r,c,stroke=0){
  g.beginPath();g.arc(x,y,r,0,Math.PI*2);
  if(stroke){g.lineWidth=stroke;g.strokeStyle=c;g.stroke()}else{g.fillStyle=c;g.fill()}
}
function line(x,y,a,b,c,w=1){
  g.beginPath();g.moveTo(x,y);g.lineTo(a,b);g.strokeStyle=c;g.lineWidth=w;g.stroke();
}
function ramp(gr,...colors){
  colors.forEach((c,i)=>gr.addColorStop(i/(colors.length-1),c));return gr;
}
function pad(x,y){
  circle(x,y,18.4,'#050713');circle(x,y,17.8,'#6d395f',.9);
  circle(x,y,14.6,'#ff26eb');
}
function felt(){
  const metal=ramp(g.createLinearGradient(0,0,45,480),'#516371','#182631','#34424e','#0d1821','#394450');
  box(-12,-12,984,504,26,metal);box(-10,-10,980,500,25,'#101b24');
  box(-7,-7,974,494,21,ramp(g.createLinearGradient(0,0,0,480),'#2c4049','#18232c','#26323d'));
  box(8,8,944,464,26,'#081820');
  box(11,11,938,458,24,ramp(g.createLinearGradient(0,12,0,458),'#25655e','#103e3e','#164445','#237067'));
  box(13,14,934,452,21,'#0d383c');
  box(20,20,920,440,20,'#0b282b');
  for(const [x1,x2] of [[67,447],[513,893]])for(const y of [22,458]){
    line(x1,y,x2,y,'#27665d',13);line(x1,y-5,x2,y-5,'#327269',1.2);
  }
  for(const x of [22,938]){
    line(x,67,x,413,'#215d58',13);line(x-5,67,x-5,413,'#2e7068',1.2);
  }
  // Cloth with directional nap and light falloff.
  const cloth=ramp(g.createRadialGradient(460,210,20,480,230,530),'#126856','#106351','#0a554b','#074139');
  box(30,30,900,420,13,cloth);
  let seed=5;
  for(let i=0;i<59000;i++){
    seed=seed*16807%2147483647;
    const x=32+seed/2147483647*896;seed=seed*16807%2147483647;
    const y=32+seed/2147483647*416;g.fillStyle=i&1?'#052d2835':'#48897b40';g.fillRect(x,y,1,.72);
  }
  for(let i=0;i<13;i++){
    const a='rgba(0,16,24,'+(.107*(1-i/13))+')';
    g.lineWidth=1;g.strokeStyle=a;g.strokeRect(30+i,30+i,900-2*i,420-2*i);
  }
  g.save();g.globalAlpha=.40;g.setLineDash([4,7]);line(255,44,255,436,'#488c7c',1.1);g.setLineDash([]);
  for(const x of [255,705]){circle(x,240,4,'#538b7e');circle(x,240,10,'#498578',1)}
  g.restore();
  // Sights and six numbered wells.
  for(let i=1;i<8;i++)if(i!==4)for(const y of [1,479])circle(30+112.5*i,y,2.1,'#697068');
  for(let i=1;i<4;i++)for(const x of [1,959])circle(x,30+105*i,2.1,'#697068');
  pockets.forEach(([x,y],i)=>{
    circle(x,y,33,'#0a2523');circle(x,y,31,ramp(g.createLinearGradient(x,y-31,x,y+31),'#1e282d','#475049','#697069'));
    circle(x,y,28.4,'#0b1315');circle(x,y,26.6,'#04090c');
    circle(x,y+2,23,ramp(g.createLinearGradient(x,y-20,x,y+23),'#04080a','#0f191b'));
    stamp(i+1,x,y+1,'bold 22px Segoe UI, sans-serif','#646b68');
  });
}
function field(){
  box(-10,-10,980,500,21,'#334857');box(-8,-8,976,496,19,'#111e2d');
  box(0,0,960,480,14,ramp(g.createRadialGradient(460,220,5,480,240,530),'#172e40','#0b1a29','#071320'));
  for(let x=24;x<960;x+=48)line(x,24,x,456,'#253748');
  for(let y=24;y<480;y+=48)line(24,y,936,y,'#253748');
  if(mode===1){
    for(let i=0;i<8;i++){
      if(i%2===0)box(i*120,0,120,480,3,'#08304745');
      if(i)line(i*120,0,i*120,479,'#27506b',1.5);
    }
    box(0,352,960,128,0,'#0e405653');
    g.setLineDash([9,7]);line(0,351,960,351,'#5591a6',2);g.setLineDash([]);
    for(let i=0;i<8;i++)line(i*120+6,463,(i+1)*120-6,463,'#28668a',6);
  }
}
function prepare(){
  back.width=view.width;back.height=view.height;g=back.getContext('2d');
  g.fillStyle='#0b1016';g.fillRect(0,0,back.width,back.height);g.setTransform(2,0,0,2,40,40);
  if(mode===0)felt();else field();
  for(let x of [0,960])for(let y of [0,480])pad(x,y);
  g=ctx;
}
function calibrationField(){
  box(-19,-19,998,518,10,'#000');
  for(let x of [0,960])for(let y of [0,480])pad(x,y);
  // Green registration tabs sit outside the playable area. A human toggles
  // this stationary optical reference. No measurements leave this device.
  for(let y of [10,470])box(438,y-7,84,14,5,'#19fa34');
}
// Separate the two warm hues even when the camera increases its red gain.
const colours=['#f7fbff','#ff710c','#f4e91b','#2433ff'];
function sphere(b,amber=false){
  const {x,y}=b;
  const soft=g.createRadialGradient(x+3,y+7,12,x+3,y+7,R+11);
  soft.addColorStop(0,'rgba(0,12,15,.70)');soft.addColorStop(1,'rgba(0,12,15,0)');
  circle(x+3,y+7,R+11,soft);
  if(amber && mode===0){
    const i=Number(amber);
    circle(x,y,R,colours[i]);
    circle(x,y,R-1.4,'#0002',2.5);circle(x-6,y-8,2.7,'#fff3');
    return;
  }
  const glass=g.createRadialGradient(x-6,y-8,1,x,y,R);
  circle(x,y,R,amber?ramp(glass,'#ffb13a','#ff9f19','#ff8611','#f6750d','#cf4d08'):ramp(glass,'#ffffff','#fcfcf2','#f0f4f6','#d2dce5','#a6b6c8'));
  if(!amber && mode===0){
    // The outer edge of the cyan disk is exactly the collision radius.
    circle(x,y,R,'#00ceff');
    circle(x,y,R-6,glass);
  }
  g.save();g.translate(x-6,y-9);g.rotate(-.5);
  g.beginPath();g.ellipse(0,0,5,2.2,0,0,Math.PI*2);g.fillStyle=amber?'#ffba45':'white';g.fill();g.restore();
}
function drawPool(){
  const a=game.balls[0];
  if(game.phase==='setup'){
    g.save();g.beginPath();g.rect(30,30,900,420);g.clip();
    g.translate(a.x,a.y);g.rotate(angle()*Math.PI/180);
    // A ball-width translucent path ends at first contact or the rail.
    const theta=angle()*Math.PI/180,ux=Math.cos(theta),uy=Math.sin(theta);
    let span=Math.min(Math.abs(ux)<1e-6?1e4:((ux>0?912:48)-a.x)/ux,
                      Math.abs(uy)<1e-6?1e4:((uy>0?432:48)-a.y)/uy);
    for(const [x,y] of pockets){
      const t=(x-a.x)*ux+(y-a.y)*uy,disc=27**2-((x-a.x)*uy-(y-a.y)*ux)**2;
      if(t>0&&disc>=0)span=Math.min(span,Math.max(0,t-Math.sqrt(disc)));
    }
    for(const b of game.balls.slice(1)){
      if(b.sunk)continue;
      const dx=b.x-a.x,dy=b.y-a.y,t=dx*ux+dy*uy;
      const disc=(2*R)**2-(dx*uy-dy*ux)**2;
      if(t>0&&disc>0&&t-Math.sqrt(disc)<span){span=t-Math.sqrt(disc)}
    }
    if(span>R){
      const beam=ramp(g.createLinearGradient(0,0,span,0),'#9da99912','#afc09d22','#b1c6aa0b');
      g.fillStyle=beam;g.fillRect(0,-R,span,2*R);
      for(let p=30;p<span-10;p+=19)circle(p,0,2.5,'#b8dac6a0');
      for(let p=55;p<span-14;p+=95){
        line(p-7,-5,p,0,'#b8dac6c9',2.25);line(p-7,5,p,0,'#b8dac6c9',2.25);
      }
    }
    let x=-28-power()*.16;
    g.shadowColor='#0007';g.shadowOffsetY=7;g.shadowBlur=6;
    // A neutral shaft keeps the amber mask clean. The green marker is
    // strictly collinear with the cue, stays on the table and avoids balls.
    const metal=ramp(g.createLinearGradient(0,-5,0,5),'#222930','#818992','#485459','#252a30');
    box(x-400,-5,398,10,3,metal);g.shadowColor='transparent';
    box(x-402,-5,218,10,2,'#212932');box(x-195,-5,4,10,1,'#92999f');
    box(x-14,-4,13,8,1,'#878d93');box(x-3,-4,4,8,1,'#295265');g.restore();
    const rad=angle()*Math.PI/180,dx=Math.cos(rad),dy=Math.sin(rad);
    // Keep the marker clear of the rail and the edge of the camera ROI.
    // A short backswing needs every available pixel, so keep the longest
    // legal position as a fallback when there is no room farther in.
    let marker=null;
    for(let len=255;len>=32;len--){
      const u=a.x-len*dx,v=a.y-len*dy;
      const clearance=Math.min(u,960-u,v,480-v);
      if(clearance<15||game.balls.some(b=>!b.sunk&&Math.hypot(b.x-u,b.y-v)<32))continue;
      if(pockets.some(([x,y])=>Math.hypot(u-x,v-y)<29))continue;
      if(!marker)marker=[u,v];
      if(len<96)break;
      if(clearance>=46){marker=[u,v];break}
    }
    if(marker){
      circle(...marker,14,'#061410');
      circle(...marker,12,'#00ff00');
    }
  }else{
    game.balls.forEach((b,i)=>{
      g.beginPath();for(const [x,y] of b.track)g.lineTo(x,y);
      g.lineWidth=3;g.strokeStyle=i?'#846128':'#577c72';g.stroke();
      if(b.sunk>0){const [x,y]=pockets[b.sunk-1];circle(x,y,33,i?'#9f621e':'#75867d',4)}
    });
  }
  game.balls.forEach((b,i)=>{if(!b.sunk)sphere(b,i)});
}
function render(){
  ctx.setTransform(1,0,0,1,0,0);ctx.drawImage(back,0,0);ctx.setTransform(2,0,0,2,40,40);
  if(blackPage){calibrationField();return}
  if(mode===0){
    const degrees=normalize(angle());
    $('degrees').textContent=degrees.toFixed(1)+'°';
    $('rotate').setAttribute('aria-valuenow',degrees.toFixed(1));
    $('ticks').style.backgroundPositionY=(degrees*2%60)+'px';
    drawPool();
  }if(mode===1)drawCatch();if(mode===2)drawMaze();
}
