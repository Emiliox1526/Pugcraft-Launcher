# Dibuja las imagenes del launcher: un mundo de bloques propio, sin texturas de Minecraft. Necesita numpy y pillow.
#   python portada.py final.png 2 portada   (launcher/app/ui/portada.jpg)
#   python portada.py taberna.png 1 taberna (tambien huerto, rio y puente: en ese orden, una bajo otra, forman tarjetas.jpg)
import numpy as np, sys, time
from PIL import Image
SS=float(sys.argv[2]) if len(sys.argv)>2 else 1
ESC=sys.argv[3] if len(sys.argv)>3 else 'portada'
ESCENAS={'portada':((113,26.5,-8),-.055,0,1.18,1600,700),'taberna':((126,21,33),.10,.42,1.05,640,360),'huerto':((98,21,8),-.10,-.62,1.0,640,360),'rio':((108,19,30),.02,-.06,1.1,640,360),'puente':((134,24,18),-.16,-.95,1.0,640,360)}
CAM,PITCH,YAW,FOV,W0,H0=ESCENAS[ESC]
W,H=int(W0*SS),int(H0*SS)
rng=np.random.default_rng(7)
NX,NY,NZ=220,64,200
V=np.zeros((NX,NY,NZ),np.uint8)
names='air grass dirt stone log leafO leafR leafY plank roof window lantern hay pumpkin barrel water path brick darkwood wheat smoke bush'.split()
B={n:i for i,n in enumerate(names)}
# ---- texturas 16x16 propias (cara 0=lado,1=arriba)
T=np.zeros((len(names),2,16,16,3),float)
def hx(h): return np.array([int(h[i:i+2],16) for i in (1,3,5)],float)/255
def noise(cols,seed,scale=1):
    r=np.random.default_rng(seed); k=16//scale
    idx=r.integers(0,len(cols),(k,k)).repeat(scale,0).repeat(scale,1)
    return np.array([hx(c) for c in cols])[idx]
def both(n,t): T[B[n],0]=t; T[B[n],1]=t
dirt=noise(['#6e4630','#7d5238','#5e3a28','#74492f'],1); both('dirt',dirt)
gt=noise(['#8f9a3c','#a3a544','#7f8c36','#b3a748'],2); T[B['grass'],1]=gt
gs=dirt.copy(); r=np.random.default_rng(3)
for x in range(16): gs[:3+r.integers(0,3),x]=gt[:6,x][:1]
for x in range(16):
    h=3+r.integers(0,3); gs[:h,x]=gt[:h,x]
T[B['grass'],0]=gs
both('stone',noise(['#6f7896','#7d86a6','#626a88','#8790ae'],4,2))
lg=np.array([hx(c) for c in ['#5a3526','#6b4230','#4b2b1f','#62392a']])[np.random.default_rng(5).integers(0,4,16)][None].repeat(16,0)
lg=lg*(0.92+0.16*np.random.default_rng(6).random((16,16,1))); T[B['log'],0]=lg
lt=np.zeros((16,16,3)); 
for y in range(16):
    for x in range(16): lt[y,x]=hx('#c48a56') if (max(abs(x-7.5),abs(y-7.5))//2)%2 else hx('#a06a40')
T[B['log'],1]=lt
both('leafO',noise(['#df7126','#ef8a35','#c25a1c','#f5a24a'],8)); both('leafR',noise(['#b5382a','#cf4a32','#982c24','#df6040'],9)); both('leafY',noise(['#e3a52e','#f2bd47','#c98a22','#f7cf68'],10))
def planks(cols,seed):
    r=np.random.default_rng(seed); t=noise(cols,seed)
    t=t*0.35+0.65*np.array([hx(c) for c in cols])[r.integers(0,len(cols),4)].repeat(4,0)[:,None]
    t[3::4]*=0.66
    for i in range(4): t[i*4:i*4+3,r.integers(0,16)]*=0.75
    return t
both('plank',planks(['#c08552','#b1764a','#cf9560'],11)); both('darkwood',planks(['#6b4230','#5a3526','#7a4c36'],12)); both('barrel',planks(['#8f563b','#7d4a33','#a0643f'],13))
T[B['barrel'],0][[2,12]]=hx('#4a4f66'); T[B['barrel'],0][[3,13]]=hx('#6a7190')
both('roof',planks(['#4863d9','#3c54bd','#5873ea'],14))
w=np.ones((16,16,3))*hx('#ffd27a'); w[[0,15]]=hx('#4b2b1f'); w[:,[0,15]]=hx('#4b2b1f'); w[7:9]=hx('#5a3526'); w[:,7:9]=hx('#5a3526'); w[1:4,1:5]=hx('#fff0bf'); both('window',w)
l=np.ones((16,16,3))*hx('#ffc55e'); l[[0,1,14,15]]=hx('#33384e'); l[:,[0,15]]=hx('#33384e'); l[5:11,5:11]=hx('#fff3c8'); both('lantern',l)
hy=noise(['#d9a63a','#e8bb55','#c8922c'],15); hy[[4,5,10,11]]*=np.array([.75,.5,.4]); T[B['hay'],0]=hy; T[B['hay'],1]=noise(['#e0b04a','#cf9c36','#eec465'],16)
pk=noise(['#df7126','#e88034','#d0641c'],17); pk[:,[0,4,8,12]]*=.75; both('pumpkin',pk)
both('water',noise(['#5d7df0','#6b8dff','#6788fa'],18,2)); both('path',noise(['#b08a5a','#a07c50','#bd9866'],19))
bk=noise(['#9a5040','#8a4538','#a85c48'],20); bk[[3,7,11,15]]=hx('#c9a08c')
for i in range(4): bk[i*4:i*4+3,(i%2)*4::8]=hx('#c9a08c')
both('brick',bk); both('wheat',noise(['#e3b548','#c99a34','#f0cc6a','#b5862a'],21)); both('smoke',noise(['#e6e2f2','#d6d2ea'],22,4)); both('bush',noise(['#6f7f34','#7f8f3c','#b5382a','#5f7030'],23))
# ---- terreno
def vn(scale,seed):
    r=np.random.default_rng(seed); gx,gz=int(NX/scale)+3,int(NZ/scale)+3; g=r.random((gx,gz))
    x=np.arange(NX)/scale; z=np.arange(NZ)/scale; xi=x.astype(int); zi=z.astype(int); fx=(x-xi); fz=(z-zi); fx=fx*fx*(3-2*fx); fz=fz*fz*(3-2*fz)
    a=g[xi][:,zi]; b=g[xi+1][:,zi]; c=g[xi][:,zi+1]; d=g[xi+1][:,zi+1]
    return (a*(1-fx[:,None])+b*fx[:,None])*(1-fz)+(c*(1-fx[:,None])+d*fx[:,None])*fz
CX=110
X,Z=np.meshgrid(np.arange(NX),np.arange(NZ),indexing='ij')
h=12+3*(vn(26,1)-.5)+1.6*(vn(9,2)-.5)
h+=np.clip((np.abs(X-CX)-26)/60,0,1)*7           # valle: los lados suben
far=np.clip((Z-85)/90,0,1); h+=far**1.3*(14+34*vn(34,4)+9*vn(12,5))*(0.45+0.55*np.clip(np.abs(X-CX-6)/55,0,1))
rio=CX+9*np.sin(Z/17)+4*np.sin(Z/7+1)-2
d=np.abs(X-rio); mask=(Z>24)&(Z<120); hr=10.0
h=np.where(mask&(d<9),np.minimum(h,hr+np.clip(d-4.2,0,9)*.75),h)
h=h.round().astype(int)
agua=mask&(d<4.6)
# explanadas para la taberna
tx0,tx1,tz0,tz1=133,151,54,68
gh=15; pad=(X>tx0-7)&(X<tx1+6)&(Z>tz0-12)&(Z<tz1+5); h[pad]=gh
for x in range(NX):
    for z in range(NZ):
        k=h[x,z]
        if k>33: V[x,:k,z]=B['stone']
        else: V[x,:k-1,z]=B['dirt']; V[x,k-1,z]=B['grass']
        if k>30 and k<=33 and (x*7+z*13)%3: V[x,k-1,z]=B['stone']
        if agua[x,z]: V[x,:9,z]=B['dirt']; V[x,9:,z]=0; V[x,9,z]=B['water']
top=lambda x,z:int(h[x,z])
def put(x,y,z,b,force=False):
    if 0<=x<NX and 0<=y<NY and 0<=z<NZ and (force or V[x,y,z]==0): V[x,y,z]=B[b]
def tree(x,z,kind,s=1):
    y=top(x,z); th=int(4+s*2)
    for i in range(th): put(x,y+i,z,'log',True)
    R=2+s; cy=y+th+ (1 if s>1 else 0)
    for dx in range(-4,5):
        for dy in range(-3,5):
            for dz in range(-4,5):
                q=(dx/R)**2+(dy/(R*.85))**2+(dz/R)**2
                if q<1.05 and (q<.75 or rng.random()<.72): put(x+dx,cy+dy,z+dz,kind if rng.random()<.86 else 'leafY')
occ=[]
def free(x,z,m):
    return all((x-a)**2+(z-b)**2>m*m for a,b in occ)
# arboles grandes elegidos a mano
for x,z,k,s in [(76,33,'leafO',2),(66,41,'leafR',2),(85,47,'leafY',1),(56,34,'leafY',2),(73,56,'leafO',2),(93,74,'leafR',1),(163,44,'leafO',2),(168,58,'leafY',2),(150,30,'leafR',1),(127,76,'leafY',1),(60,58,'leafO',2)]:
    if not agua[x,z]: tree(x,z,k,s); occ.append((x,z))
n=0
while n<230:
    x=int(rng.integers(6,NX-6)); z=int(rng.integers(58,170))
    if agua[max(0,x-4):x+5,z].any() or h[x,z]>31 or (tx0-9<x<tx1+8 and z<tz1+6) or not free(x,z,5.2 if z<110 else 4.2): continue
    tree(x,z,['leafO','leafR','leafY','leafO'][rng.integers(0,4)],int(rng.integers(1,3))); occ.append((x,z)); n+=1
# taberna
y0=gh
for x in range(tx0,tx1+1):
    for z in range(tz0,tz1+1):
        edge=x in(tx0,tx1) or z in(tz0,tz1); put(x,y0-1,z,'brick',True)
        for y in range(y0,y0+9):
            if edge:
                post=(x-tx0)%6==0 and z in(tz0,tz1) or (z-tz0)%7==0 and x in(tx0,tx1) or y==y0+4
                put(x,y,z,'brick' if y==y0 else 'log' if post else 'plank',True)
for x in (tx0+2,tx0+3,tx0+4,tx0+14,tx0+15,tx0+16):
    for y in (y0+2,y0+3): put(x,y,tz0,'window',True)
for x in (tx0+2,tx0+3,tx0+8,tx0+9,tx0+10,tx0+15,tx0+16):
    for y in (y0+6,y0+7): put(x,y,tz0,'window',True)
for z in (tz0+3,tz0+4,tz0+10,tz0+11):
    for y in (y0+2,y0+3,y0+6,y0+7): put(tx0,y,z,'window',True)
for x in (tx0+8,tx0+9,tx0+10):
    for y in range(y0,y0+3): put(x,y,tz0,'darkwood',True)
mid=(tz0+tz1)/2
for i in range(0,9):                                  # tejado
    for x in range(tx0-2,tx1+3):
        for z in (tz0-1+i,tz1+1-i):
            put(x,y0+9+i,z,'roof',True)
        if False: pass
    for x in (tx0,tx1):
        for z in range(tz0+i,tz1-i+1): put(x,y0+9+i,z,'plank')
for x in (tx0,tx1):
    for y in (y0+11,y0+12):
        for z in (int(mid),int(mid)+1): put(x,y,z,'window',True)
for y in range(y0+9,y0+22):                           # chimenea
    for a in (0,1):
        for b in (0,1): put(tx1-4+a,y,tz0+9+b,'brick',True)
for dx,dy,dz,s in [(0,24,0,1),(2,27,1,2),(5,31,2,2),(10,34,3,3)]:
    for a in range(-s,s+1):
        for b in range(-(s//2),s//2+1):
            for c in range(-s,s+1):
                if abs(a)+abs(b)+abs(c)<=s+1 and rng.random()<.9: put(tx1-4+dx+a,y0+dy+b,tz0+9+dz+c,'smoke')
for x in range(tx0+6,tx0+13):                         # porche
    for z in range(tz0-4,tz0): put(x,y0+4,z,'roof',True)
for x in (tx0+6,tx0+12):
    for y in range(y0,y0+4): put(x,y,tz0-4,'log',True)
put(tx0+7,y0+3,tz0-4,'lantern',True); put(tx0+11,y0+3,tz0-4,'lantern',True)
lights=[(tx0+9,y0+3,tz0-5,1.5),(tx0+3,y0+3,tz0-2,.9),(tx0+15,y0+3,tz0-2,.9),(tx0-2,y0+3,tz0+4,.8),(tx0-2,y0+3,tz0+11,.8)]
def stack(x,z,bs):
    y=top(x,z) if not pad[x,z] else y0
    for i,b in enumerate(bs): put(x,y+i,z,b,True)
for x,z,b in [(tx0+1,tz0-2,['barrel','barrel']),(tx0+2,tz0-2,['barrel']),(tx0,tz0-2,['barrel']),(tx0+1,tz0-3,['barrel']),(tx0+15,tz0-3,['hay','hay']),(tx0+16,tz0-3,['hay']),(tx0+16,tz0-2,['hay','hay','hay']),(tx0+17,tz0-2,['hay']),(tx0+14,tz0-5,['pumpkin']),(tx0+4,tz0-6,['pumpkin']),(tx0-3,tz0-5,['pumpkin'])]: stack(x,z,b)
def post(x,z):
    y=top(x,z)
    for i in range(3): put(x,y+i,z,'log',True)
    put(x,y+3,z,'lantern',True); lights.append((x,y+3,z-1,1.1))
for x,z in [(124,30),(130,42),(96,37),(88,30),(100,62),(120,58)]: post(x,z)
# camino de la puerta al puente
def camino(x0,z0,x1,z1,w=1):
    for t in np.linspace(0,1,200):
        x=x0+(x1-x0)*t; z=z0+(z1-z0)*t+2*np.sin(t*6)
        for a in range(-w,w+1):
            for b in range(-w,w+1):
                i,j=int(x+a),int(z+b)
                if not agua[i,j] and V[i,h[i,j]-1,j]==B['grass']: V[i,h[i,j]-1,j]=B['path']
camino(tx0+9,tz0-2,118,34); camino(98,36,66,30); camino(tx0+9,tz0-6,134,20)
bz=34                                                  # puente
for x in range(96,124):
    for z in range(bz-1,bz+3):
        if V[x,12,z]==0 and 97<x<122: put(x,12,z,'plank',True)
    if 97<x<122:
        for z in (bz-2,bz+3):
            put(x,12,z,'darkwood',True)
            if x%4==2: put(x,13,z,'darkwood',True); put(x,14,z,'darkwood',True)
            if z>bz: put(x,14,z,'darkwood',True)
# huerto: trigo, calabazas, heno a la izquierda
for x in range(62,90):
    for z in range(19,29):
        y=top(x,z)
        if (x%5) in(0,1,2) and V[x,y-1,z]==B['grass']:
            V[x,y-1,z]=B['dirt']; put(x,y,z,'wheat') if rng.random()<.93 else put(x,y,z,'pumpkin')
for x,z,b in [(91,27,['hay','hay']),(92,27,['hay']),(91,26,['hay']),(93,24,['pumpkin']),(90,23,['pumpkin']),(95,29,['barrel']),(96,29,['barrel','barrel'])]: stack(x,z,b)
for _ in range(260):
    x=int(rng.integers(20,200)); z=int(rng.integers(16,90)); y=top(x,z)
    if not agua[x,z] and not pad[x,z] and V[x,y-1,z]==B['grass'] : put(x,y,z,'bush' if rng.random()<.6 else 'pumpkin' if rng.random()<.3 else 'leafO')
# ---- camara
cam=np.array(CAM,float)+.01; pitch=PITCH; fov=FOV
px=(np.arange(W)+.5)/W*2-1; py=1-(np.arange(H)+.5)/H*2
u=np.tan(fov/2); dx=px[None,:]*u; dy=py[:,None]*u*H/W
D=np.stack([np.broadcast_to(dx,(H,W)),np.broadcast_to(dy,(H,W))*np.cos(pitch)+np.sin(pitch),np.cos(pitch)-np.broadcast_to(dy,(H,W))*np.sin(pitch)],-1).reshape(-1,3)
cy_,sy_=np.cos(YAW),np.sin(YAW); D=np.stack([D[:,0]*cy_+D[:,2]*sy_,D[:,1],D[:,2]*cy_-D[:,0]*sy_],-1)
D/=np.linalg.norm(D,axis=1,keepdims=True)
def trace(O,D,maxs,anyhit=False):
    n=len(D); hit=np.zeros(n,np.uint8); axis=np.zeros(n,np.int8); dist=np.full(n,1e9); cell=np.zeros((n,3),np.int32)
    D=np.where(np.abs(D)<1e-9,1e-9,D); st=np.sign(D).astype(np.int32); inv=np.abs(1/D)
    c=np.floor(O).astype(np.int32); tm=np.where(D>0,(c+1-O),(O-c))*inv
    idx=np.arange(n); ax=np.zeros(n,np.int8); t=np.zeros(n)
    dims=np.array([NX,NY,NZ])
    for s in range(maxs):
        ax=np.argmin(tm,1); r=np.arange(len(idx)); t=tm[r,ax].copy(); tm[r,ax]+=inv[r,ax]; c[r,ax]+=st[r,ax]
        ins=((c>=0)&(c<dims)).all(1); b=np.zeros(len(idx),np.uint8); cc=c[ins]; b[ins]=V[cc[:,0],cc[:,1],cc[:,2]]
        hh=b>0
        if hh.any():
            k=idx[hh]; hit[k]=b[hh]; axis[k]=ax[hh]; dist[k]=t[hh]; cell[k]=c[hh]
        gone=((c<0)&(st<0)|(c>=dims)&(st>0)).any(1)
        keep=~(hh|gone)
        if not keep.any(): break
        idx,c,tm,inv,st=idx[keep],c[keep],tm[keep],inv[keep],st[keep]
    return hit,axis,dist,cell
t0=time.time()
O=np.broadcast_to(cam,D.shape)
hit,axis,dist,cell=trace(O,D,620); print('rayos',time.time()-t0)
# cielo
def lerp(stops,t):
    xs=[s[0] for s in stops]; cs=np.array([hx(s[1]) for s in stops]); return np.stack([np.interp(t,xs,cs[:,i]) for i in range(3)],-1)
el=D[:,1]
elq=np.round(el*90)/90
sky=lerp([(-.2,'#f7b27a'),(.02,'#f9bd86'),(.08,'#f3b7a4'),(.15,'#b9b0ee'),(.25,'#7f9aff'),(.42,'#5674ec'),(.7,'#3a50bd')],elq)
# nubes de bloques en un plano
ty=(70-cam[1])/np.maximum(el,1e-3); cx=(cam[0]+D[:,0]*ty)/13; cz=(cam[2]+D[:,2]*ty)/13
cn=np.random.default_rng(31); G=cn.random((64,64)); G=(G+np.roll(G,1,0)+np.roll(G,1,1)+np.roll(G,2,0))/4
cl=(G[np.floor(cx).astype(int)%64,np.floor(cz).astype(int)%64]>.60)&(el>.05)&(ty<900)
a=np.where(cl,np.clip(1-ty/900,0,1)*.75,0)[:,None]; sky=sky*(1-a)+hx('#ffe6d2')*a
col=sky.copy()
m=hit>0; P=O[m]+D[m]*dist[m][:,None]; ax=axis[m]; bb=hit[m]; cc=cell[m]; sg=-np.sign(D[m][np.arange(m.sum()),ax]); 
N=np.zeros_like(P); N[np.arange(len(P)),ax]=sg
f=P-cc
uu=np.where(ax==0,f[:,2],f[:,0]); vv=np.where(ax==1,f[:,2],1-f[:,1])
ui=np.clip((uu*16).astype(int),0,15); vi=np.clip((vv*16).astype(int),0,15)
tex=T[bb,(ax==1).astype(int),vi,ui]
sun=np.array([-.62,.55,-.56]); sun/=np.linalg.norm(sun)
ndl=np.clip(N@sun,0,1)
sh=np.zeros(len(P)); k=ndl>0
q=(np.floor(P*16)+.5)/16
start=P+N*.02
s,_,_,_=trace(start[k],np.broadcast_to(sun,(k.sum(),3)),160); sh[k]=(s==0); print('sombra',time.time()-t0)
# oclusion suave: muestras cortas alrededor
ao=np.zeros(len(P)); r2=np.random.default_rng(5); dirs=r2.normal(size=(22,3)); dirs/=np.linalg.norm(dirs,axis=1,keepdims=True)
for d_ in dirs:
    v=np.where((N@d_)[:,None]<0,-d_,d_)
    for L in (.6,1.5,2.8):
        g=np.floor(P+N*.05+v*L).astype(int); ok=((g>=0)&(g<[NX,NY,NZ])).all(1); o=np.zeros(len(P),bool); o[ok]=V[g[ok,0],g[ok,1],g[ok,2]]>0; ao+=o*(1/(1+L))
ao=np.clip(1-ao/(22*1.22)*1.25,.25,1)
amb=hx('#a9a6e0')*(.52+.22*(N[:,1:2]>0)); 
lit=amb*ao[:,None]+np.array([1.0,.74,.50])*1.15*(ndl*sh)[:,None]+np.array([.95,.6,.45])*.16*ao[:,None]
for lx,ly,lz,p in lights:
    v=np.array([lx+.5,ly+.5,lz+.5])-P; d2=(v**2).sum(1); nl=np.clip((v*N).sum(1)/np.sqrt(d2)+.35,0,1); lit+=np.array([1,.62,.25])*(p*nl*3.2/(1+d2*.35))[:,None]
c=tex*lit
em=(bb==B['window'])|(bb==B['lantern']); c[em]=tex[em]*1.12
wa=bb==B['water']                                     # agua: refleja el cielo
refl=D[m][wa].copy(); refl[:,1]*=-1; 
c[wa]=c[wa]*.45+lerp([(0,'#f9bd86'),(.15,'#b9b0ee'),(.35,'#6b8dff'),(.7,'#4863d9')],refl[:,1])*.55
dm=dist[m]; fog=np.clip((dm-70)/190,0,.80)**1.15; fc=lerp([(-.2,'#e9b09a'),(.05,'#e7b1a4'),(.2,'#a9acee')],D[m][:,1])
c=c*(1-fog[:,None])+fc*fog[:,None]
col[m]=c
img=np.clip(col,0,1).reshape(H,W,3)
g=img**.95; img=g
SS=int(SS)
if SS>1: img=img.reshape(H//SS,SS,W//SS,SS,3).mean((1,3))
Image.fromarray((np.clip(img,0,1)*255).astype(np.uint8)).save(sys.argv[1]); print('ok',time.time()-t0)
