import random, sys, os
OOFP=float(os.environ.get('OOFP','0'))
seed=int(sys.argv[1]); n=int(sys.argv[2]); mode=sys.argv[3] if len(sys.argv)>3 else 'flex'
r=random.Random(seed)
def L(extra=()):
    return r.choice(['20','40','80','120','50%','25%','auto','min','max']+list(extra))
def al(): return r.choice(['start','end','center','stretch','flexstart','flexend','baseline'])
def alc(): return r.choice(['start','end','center','stretch','spacebetween','spaceevenly','spacearound','flexstart','flexend'])
def node(p,k,depth,out,mode):
    props=[]
    if r.random()<0.3: props.append('w='+L())
    if r.random()<0.3: props.append('h='+L())
    if r.random()<0.12: props.append('minw=%s'%r.choice(['20','60','10%']))
    if r.random()<0.12: props.append('maxw=%s'%r.choice(['30','70','40%']))
    if r.random()<0.12: props.append('minh=%s'%r.choice(['20','60','10%']))
    if r.random()<0.12: props.append('maxh=%s'%r.choice(['30','70','40%']))
    if r.random()<0.2: props.append('mar=%d'%r.choice([3,8]))
    if r.random()<0.08: props.append('marl=auto')
    if r.random()<0.05: props.append('marr=auto')
    if r.random()<0.05: props.append('mart=auto')
    if r.random()<0.05: props.append('marb=auto')
    if r.random()<0.2: props.append('pad=%d'%r.choice([2,6]))
    if r.random()<0.1: props.append('border=1,2,3,4')
    if r.random()<0.15: props.append('box=1')
    if r.random()<0.15: props.append('ar=%s'%r.choice(['0.5','1','2','1.5']))
    if r.random()<0.1: props.append('ord=%d'%r.choice([-1,1,2]))
    if r.random()<0.08: props.append('pos=rel')
    if p>=0 and r.random()<float(__import__('os').environ.get('OOFP','0')): props.append('pos='+r.choice(['abs','abs','fixed']))
    if r.random()<0.3 and OOFP: props.append('inset=%s,%s,%s,%s'%tuple(r.choice(['auto','auto','0','5','10%']) for _ in range(4)))
    if r.random()<0.08: props.append('inset=%d,auto,%d,auto'%(r.choice([2,5]),r.choice([1,3])))
    if r.random()<0.1: props.append('ovx='+r.choice(['scroll','hidden','clip']))
    if r.random()<0.1: props.append('ovy='+r.choice(['scroll','hidden','clip']))
    if r.random()<0.06: props.append('sbw=%d'%r.choice([6,12]))
    if r.random()<0.05: props.append('contain='+r.choice(['layout','paint','size']))
    if r.random()<0.06: props.append('rtl=1')
    if p>=0 and r.random()<0.04: props.append('disp=none')
    if r.random()<0.1: props.append('wholerows=1')
    if p>=0 and r.random()<0.4: props.append('flex=%s'%r.choice(['1','2','0.5']))
    if p>=0 and r.random()<0.2: props.append('shrink=%s'%r.choice(['0','2','1']))
    if p>=0 and r.random()<0.25: props.append('basis=%s'%r.choice(['20','60','30%','auto','min','max']))
    if p>=0 and r.random()<0.2: props.append('as='+al())
    isc = depth<2 and r.random()<0.45
    if isc:
        d=r.choice(['flex','flex','flex','block','flowroot']) if mode=='mix' else 'flex'
        props.append('disp='+d)
        if d=='flex':
            if r.random()<0.5: props.append('dir='+r.choice(['row','col','rowrev','colrev']))
            if r.random()<0.3: props.append('wrap='+r.choice(['wrap','rev']))
            if r.random()<0.3: props.append('gap=%d,%d'%(r.choice([0,4,9]),r.choice([0,3,7])))
            for key,f in (('ai',al),('jc',alc),('ac',alc)):
                if r.random()<0.3: props.append(key+'='+f())
        elif r.random()<0.3: props.append('ta='+r.choice(['center','right','left']))
    else:
        if r.random()<0.7: props.append('msz=%d,%d'%(r.choice([5,10,30,60,90]),r.choice([5,10,20,40,70])))
    out.append('node %d %d %s'%(k,p,' '.join(props)))
    return isc
for i in range(n):
    out=[]
    cnt=[0]
    def build(p,depth):
        k=cnt[0]; cnt[0]+=1
        isc=node(p,k,depth,out,mode if p>=0 else 'flex')
        if isc:
            for _ in range(r.randint(1,5)):
                if cnt[0]<30: build(k,depth+1)
    build(-1,0)
    # fix root: force container & sizes
    out[0]=out[0].replace('node 0 -1','node 0 -1 disp=%s'%('flex' if mode=='flex' else r.choice(['flex','block'])),1)
    print('scene %sf%d_%d %s %s'%(mode,seed,i,r.choice(['400','max','min','250']),r.choice(['300','max','min','180'])))
    print('\n'.join(out)); print('end')
