"""A page to try routes on a tile's mesh: the game's minimap, the mesh, click a start and a goal.
python tools/navmesh/viewer.py azeroth|kalimdor in.mesh out.html      (local use only: it holds the game's picture)"""
import base64
import io
import json
import sys

import overlay
import terrain

PAGE = """<!doctype html><meta charset="utf-8"><title>Navmesh: %TITLE%</title>
<style>body{margin:0;background:#111;color:#ddd;font:14px sans-serif;text-align:center}
canvas{max-width:100vw;max-height:calc(100vh - 34px);cursor:crosshair}p{margin:8px}</style>
<p><b>%TITLE%</b> &nbsp; 1. click the start &nbsp; 2. click the goal &nbsp;|&nbsp;
<label><input type="checkbox" id="m" checked> mesh</label> &nbsp; <span id="s"></span></p>
<canvas id="c" width="1400" height="1400"></canvas>
<script>
const D=%DATA%, W=1400, c=document.getElementById('c'), g=c.getContext('2d'), img=new Image();
const P=D.polys.map(p=>p.v.map(i=>D.verts[i]));
const mid=P.map(p=>[p.reduce((s,v)=>s+v[0],0)/p.length,p.reduce((s,v)=>s+v[1],0)/p.length,p.reduce((s,v)=>s+v[2],0)/p.length]);
let start=null, goal=null, path=null;
const cross=(a,b,p)=>(b[0]-a[0])*(p[1]-a[1])-(b[1]-a[1])*(p[0]-a[0]);
function inside(p,pt){let s=0;for(let i=0;i<p.length;i++){const k=cross(p[i],p[(i+1)%p.length],pt);
  if(k){if(s&&Math.sign(k)!==s)return false;s=Math.sign(k);}}return true;}
function locate(pt){let best=-1;for(let i=0;i<P.length;i++)if(inside(P[i],pt)&&(best<0||mid[i][2]>mid[best][2]))best=i;return best;}
const dist=(a,b)=>Math.hypot(a[0]-b[0],a[1]-b[1]);
function astar(a,b,pa,pb){
  const best=new Map([[a,0]]), from=new Map(), at=new Map([[a,pa]]), heap=[[dist(pa,pb),a]];
  const push=e=>{heap.push(e);let i=heap.length-1;while(i){const u=(i-1)>>1;if(heap[u][0]<=heap[i][0])break;[heap[u],heap[i]]=[heap[i],heap[u]];i=u;}};
  const pop=()=>{const top=heap[0],last=heap.pop();if(heap.length){heap[0]=last;let i=0;for(;;){let k=2*i+1;if(k>=heap.length)break;
    if(k+1<heap.length&&heap[k+1][0]<heap[k][0])k++;if(heap[i][0]<=heap[k][0])break;[heap[i],heap[k]]=[heap[k],heap[i]];i=k;}}return top;};
  const done=new Set();
  while(heap.length){const n=pop()[1];if(done.has(n))continue;done.add(n);
    if(n===b){const way=[];let k=n;while(k!==a){const [prev,portal]=from.get(k);way.unshift(portal);k=prev;}return way;}
    for(const [m,l,r] of D.links[n]){const q=m===b?pb:[(l[0]+r[0])/2,(l[1]+r[1])/2];
      const cost=best.get(n)+dist(at.get(n),q);
      if(!best.has(m)||cost<best.get(m)){best.set(m,cost);at.set(m,q);from.set(m,[n,[l,r,n,m]]);push([cost+dist(q,pb),m]);}}}
  return null;}
// pull the string tight through the portals (the usual funnel)
function funnel(portals,pa,pb){
  const gates=[[pa,pa]];
  for(const [l,r,n] of portals){const o=mid[n],m=[(l[0]+r[0])/2,(l[1]+r[1])/2];
    gates.push(cross(o,m,l)>0?[l,r]:[r,l]);}
  gates.push([pb,pb]);
  const out=[pa];let apex=pa,left=pa,right=pa,li=0,ri=0;
  const eq=(a,b)=>Math.abs(a[0]-b[0])<1e-3&&Math.abs(a[1]-b[1])<1e-3;
  for(let i=1;i<gates.length;i++){const l=gates[i][0],r=gates[i][1];
    if(cross(apex,right,r)>=0){ if(eq(apex,right)||cross(apex,left,r)<0){right=r;ri=i;}
      else{out.push(left);apex=left;i=li;left=right=apex;li=ri=i;continue;}}
    if(cross(apex,left,l)<=0){ if(eq(apex,left)||cross(apex,right,l)>0){left=l;li=i;}
      else{out.push(right);apex=right;i=ri;left=right=apex;li=ri=i;continue;}}}
  out.push(pb);return out;}
function draw(){
  g.drawImage(img,0,0,W,W);
  if(document.getElementById('m').checked){g.lineWidth=1;
    D.polys.forEach((p,i)=>{g.strokeStyle=p.a===2?'#5ac8ff':'#ffff7888';g.beginPath();
      P[i].forEach((v,k)=>k?g.lineTo(v[0],v[1]):g.moveTo(v[0],v[1]));g.closePath();g.stroke();});}
  if(path){g.lineJoin='round';for(const [w,col] of [[9,'#000'],[5,'#ff3df0']]){g.lineWidth=w;g.strokeStyle=col;g.beginPath();
    path.forEach((v,k)=>k?g.lineTo(v[0],v[1]):g.moveTo(v[0],v[1]));g.stroke();}}
  for(const [p,col] of [[start,'#3f3'],[goal,'#f33']])if(p){g.fillStyle=col;g.beginPath();g.arc(p[0],p[1],9,0,7);g.fill();g.stroke();}
}
c.onclick=e=>{const r=c.getBoundingClientRect(),pt=[(e.clientX-r.left)*W/r.width,(e.clientY-r.top)*W/r.height],s=document.getElementById('s');
  if(!start||goal){start=pt;goal=null;path=null;s.textContent=locate(pt)<0?'start off the mesh':'';}
  else{goal=pt;const a=locate(start),b=locate(goal);
    if(a<0||b<0)s.textContent=(a<0?'start':'goal')+' off the mesh';
    else{const t=performance.now(),way=astar(a,b,start,goal);
      if(!way)s.textContent='no way';
      else{path=funnel(way,start,goal);let len=0;for(let i=1;i<path.length;i++)len+=dist(path[i-1],path[i]);
        s.textContent=Math.round(len*D.yards)+' yards, '+(performance.now()-t).toFixed(1)+' ms';}}}
  draw();};
document.getElementById('m').onchange=draw;
img.onload=draw;img.src='data:image/jpeg;base64,%IMG%';
</script>"""


def main(name, mesh, out):
    verts, polys, ways, box = [], [], [], None
    for line in open(mesh):
        p = line.split()
        if p[0] == "b":
            box = [float(v) for v in p[1:]]
        elif p[0] == "v":
            verts.append(tuple(float(v) for v in p[1:]))
        elif p[0] == "l":
            ways.append((int(p[1]), int(p[2]), [float(v) for v in p[3:6]], [float(v) for v in p[6:9]]))
        else:
            polys.append((int(p[1]), [int(v) for v in p[2:]]))
    side = box[2] - box[0]
    tx, ty = int(round(32 - box[2] / terrain.TILE)), int(round(32 - box[3] / terrain.TILE))
    s = overlay.SIZE
    px = lambda v: [round((box[2] - v[0]) / side * s, 1), round((box[3] - v[2]) / side * s, 1), round(v[1], 2)]
    number, kept = {}, []
    for i, (a, idx) in enumerate(polys):
        if a:
            number[i] = len(kept)
            kept.append((a, idx))
    links = [[] for _ in kept]
    for i, j, l, r in ways:
        if i in number and j in number:
            links[number[i]].append((number[j], l, r))
            links[number[j]].append((number[i], l, r))
    polys = kept
    data = {"verts": [px(v) for v in verts], "polys": [{"a": a, "v": idx} for a, idx in polys],
            "links": [[[j, px(l), px(r)] for j, l, r in row] for row in links], "yards": side / s}
    pic = io.BytesIO()
    overlay.minimap(name, tx, ty).resize((s, s), 3).save(pic, "JPEG", quality=85)
    page = PAGE.replace("%TITLE%", mesh.replace("\\", "/").split("/")[-1][:-5]).replace(
        "%DATA%", json.dumps(data, separators=(",", ":"))).replace("%IMG%", base64.b64encode(pic.getvalue()).decode())
    open(out, "w", encoding="utf-8").write(page)
    print(out, "polygons", len(polys), "links", sum(map(len, links)) // 2)


if __name__ == "__main__":
    main(*sys.argv[1:])
