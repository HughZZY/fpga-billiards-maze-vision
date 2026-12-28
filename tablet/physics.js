/* Independent forward simulation. No aiming solver, telemetry or network I/O.
   Units are relative to the rectangle between the four magenta reference dots. */
(function(root){
  'use strict';
  const friction=125,R=18,dt=1/240,rail=.90,elasticity=.97;
  const pockets=[[43,43],[480,43],[917,43],[43,437],[480,437],[917,437]];
  const clamp=(x,lo,hi)=>Math.max(lo,Math.min(hi,x));
  function ball(x,y){return {x,y,vx:0,vy:0,sunk:0,rail:0,track:[[x,y]]}}
  function layout(...xy){
    const balls=[];
    for(let i=0;i<xy.length;i+=2){
      const b=ball(xy[i],xy[i+1]);if(xy[i]===null)b.sunk=-1;
      balls.push(b);
    }
    return {balls,time:0,phase:'setup',touch:false,notes:[]};
  }
  function strike(game,angle,power){
    if(game.phase!=='setup' || !Number.isFinite(angle) || !Number.isFinite(power)
       || angle<0 || angle>=360 || power<1 || power>100) return false;
    const b=game.balls[0],a=angle*Math.PI/180;
    b.vx=9*power*Math.cos(a); b.vy=9*power*Math.sin(a);
    game.phase='roll';game.angle=angle;game.power=power;return true;
  }
  function move(b,t){b.x+=b.vx*t;b.y+=b.vy*t}
  function hit(game,b,i,log){
    if(b.sunk)return;
    for(let j=0;j<6;j++){
      const [x,y]=pockets[j];
      // Ball center must reach a pocket before it reaches the cushion nose.
      if((b.x-x)**2+(b.y-y)**2<=27**2){
        b.sunk=j+1;b.vx=b.vy=0;
        if(log)game.notes.push([game.time,'sink',i,j+1]);
        return;
      }
    }
    let bank=false;
    if(b.x<48 && b.vx<0 || b.x>912 && b.vx>0){
      b.x=2*clamp(b.x,48,912)-b.x;b.vx*=-rail;bank=true;
    }
    if(b.y<48 && b.vy<0 || b.y>432 && b.vy>0){
      b.y=2*clamp(b.y,48,432)-b.y;b.vy*=-rail;bank=true;
    }
    if(bank){b.rail++;if(log)game.notes.push([game.time,'bank',i])}
    const v=Math.hypot(b.vx,b.vy);
    if(v>0){
      const f=Math.max(0,1-friction*dt/v);
      b.vx*=f;b.vy*=f;
    }
  }
  function step(game,log=true){
    if(game.phase!=='roll')return;
    // Earliest contact across all live pairs, with remaining time available
    // to the next pair (including a transfer through two touching balls).
    const balls=game.balls;
    let left=dt;
    for(let count=0;count<12 && left>1e-10;count++){
      let t=left,ia=-1,ib=-1;
      for(let i=0;i<balls.length;i++)for(let j=i+1;j<balls.length;j++){
        const a=balls[i],b=balls[j];
        if(a.sunk||b.sunk)continue;
        const dx=b.x-a.x,dy=b.y-a.y,vx=a.vx-b.vx,vy=a.vy-b.vy;
        const speed2=vx*vx+vy*vy,proj=dx*vx+dy*vy;
        const gap=dx*dx+dy*dy-4*R*R;
        if(proj<=1e-8 || gap>2*proj*t)continue;
        const disc=proj*proj-speed2*gap;
        if(disc<0)continue;
        const when=Math.max(0,(proj-Math.sqrt(disc))/speed2);
        if(when<=t){t=when;ia=i;ib=j}
      }
      for(const p of balls)if(!p.sunk)move(p,t);
      left-=t;
      if(ia<0)break;
      const a=balls[ia],b=balls[ib],vx=a.vx-b.vx,vy=a.vy-b.vy;
      {
        const distance=Math.hypot(b.x-a.x,b.y-a.y)||1;
        const nx=(b.x-a.x)/distance,ny=(b.y-a.y)/distance;
        const impulse=(1+elasticity)*.5*(nx*vx+ny*vy);
        a.vx-=impulse*nx; a.vy-=impulse*ny;
        b.vx+=impulse*nx; b.vy+=impulse*ny;
        game.touch=true;
        if(log)game.notes.push([game.time+dt-left,'touch',ia,ib]);
      }
    }
    game.time+=dt;
    for(let i=0;i<balls.length;i++)hit(game,balls[i],i,log);
    if(log)for(const p of game.balls){
      const last=p.track[p.track.length-1];
      if(Math.abs(last[0]-p.x)+Math.abs(last[1]-p.y)>3)p.track.push([p.x,p.y]);
    }
    if(balls.every(b=>!b.vx && !b.vy))game.phase='done';
  }
  // Carry the exact resting coordinates into the next shot, without rounding.
  function nextShot(game){
    if(game.phase!=='done')return null;
    const [a,...others]=game.balls;
    if(others.every(b=>b.sunk))return null;
    const x=a.sunk?[240,720,360,600,480].find(x=>others.every(b=>b.sunk||Math.hypot(b.x-x,b.y-240)>2*R+4)):a.x;
    return [x,a.sunk?240:a.y,...others.flatMap(b=>b.sunk?[null,null]:[b.x,b.y])];
  }
  const api={friction,R,dt,pockets,clamp,layout,strike,step,nextShot};
  if(typeof module==='object')module.exports=api;else root.Table=api;
})(globalThis);
