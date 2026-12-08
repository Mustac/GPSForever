import numpy as np, sys
from PIL import Image
T=533.33333
def load(n):
    z=np.load(n+'.npz'); return {k:z[k] for k in z.files}
def rc(x,y): return (32-y/T)*128, (32-x/T)*128
def render(g, x0,x1,y0,y1, out, scale=1):
    r0,c1=rc(x0,y0); r1,c0=rc(x1,y1)  # x grows west: west edge x1 -> col c0
    r0,r1=int(min(rc(x0,y1)[0],rc(x0,y0)[0])),int(max(rc(x0,y1)[0],rc(x0,y0)[0]))
    c0,c1=int(rc(x1,0)[1]),int(rc(x0,0)[1])
    s=g['steep'][r0:r1,c0:c1]; f=g['flags'][r0:r1,c0:c1]; h=g['h'][r0:r1,c0:c1].astype(float)
    hn=(h-h.min())/max(1,(h.max()-h.min()))
    img=np.zeros(s.shape+(3,),np.uint8)
    base=(90+140*hn)
    img[...,0]=base; img[...,1]=base; img[...,2]=base*0.8
    img[f&4>0]=(70,120,220)
    img[f&8>0]=(30,50,140)
    img[s>=2]=(200,40,40)
    img[(s==1)]=(220,160,60)
    img[f&2>0]=(255,0,255)
    img[f&1==0]=(0,0,0)
    im=Image.fromarray(img)
    if scale!=1: im=im.resize((int(im.width*scale),int(im.height*scale)))
    im.save(out); print(out, im.size)
if __name__=='__main__':
    g=load(sys.argv[1]); render(g,*map(float,sys.argv[2:6]),sys.argv[6], float(sys.argv[7]) if len(sys.argv)>7 else 1)
