import sys
def parse(p):
    d={};cur=None
    for l in open(p):
        t=l.split()
        if not t: continue
        if t[0]=='scene': cur=t[1]; d[cur]=[]
        else: d[cur].append([float(x) for x in t[1:]])
    return d
g=parse(sys.argv[1]); m=parse(sys.argv[2])
ncol=int(sys.argv[3]) if len(sys.argv)>3 else 99
mx=0; bad=[]
for k in g:
    if k not in m: bad.append((k,'missing')); continue
    worst=0
    for a,b in zip(g[k],m[k]):
        for x,y in list(zip(a,b))[:ncol]: worst=max(worst,abs(x-y))
    if len(g[k])!=len(m[k]): worst=9e9
    if worst>1e-3: bad.append((k,worst))
    mx=max(mx,worst) if worst<9e9 else mx
print('scenes',len(g),'max err (matching)',mx,'bad',len(bad))
for b in bad: print(b)
