// Independent tablet check, run on demand. No network or serial input.
// Try each possible exit from the main path, disallowing other main cells
// inside the detour. Favour the widest bypass, then the exit nearer the goal,
// then the shortest way between the two junctions.
function mazeRoutes(wall,source,target,neighbors){
  function trace(parent,end){
    const route=[];
    for(let i=end;i>=0;i=parent[i])route.push(i);
    return route.reverse();
  }
  const from=new Int16Array(wall.length).fill(-2),q=[source];
  from[source]=-1;
  for(let h=0;h<q.length && from[target]===-2;h++){
    for(const j of neighbors(q[h])){
      if(wall[j]||from[j]!==-2)continue;
      from[j]=q[h];q.push(j);
    }
  }
  if(from[target]===-2)return {main:[],other:[],branch:[]};
  const main=trace(from,target),rank=new Int16Array(wall.length).fill(-1);
  main.forEach((v,k)=>rank[v]=k);
  let span=0,other=[],branch=[];
  for(let end=main.length-1;end>span;end--){
    from.fill(-2);from[main[end]]=-1;q.length=0;q.push(main[end]);
    for(let h=0;h<q.length;h++){
      for(const j of neighbors(q[h])){
        if(wall[j]||from[j]!==-2)continue;
        const start=rank[j];
        if(start<0){from[j]=q[h];q.push(j);continue}
        if(!h || end-start<=span)continue;
        span=end-start;
        branch=[j,...trace(from,q[h]).reverse()];
        other=[...main.slice(0,start),...branch,...main.slice(end+1)];
      }
    }
  }
  return {main,other,branch};
}
if(typeof module!=='undefined')module.exports=mazeRoutes;
