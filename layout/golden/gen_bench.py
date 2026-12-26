import sys
# usage: gen_bench.py N -> one scene with ~N nodes: root col -> sections (col) -> rows (row) -> 10 leaves
n=int(sys.argv[1]); per_sec=111
secs=max(1,n//per_sec)
out=[];k=[0]
def node(p,props):
    i=k[0];k[0]+=1;out.append('node %d %d %s'%(i,p,props));return i
root=node(-1,'dir=col w=800')
leafn=0
for s in range(secs):
    sid=node(root,'dir=col pad=4 gap=0,6')
    for r in range(10):
        rid=node(sid,'dir=row gap=4,0 pad=2')
        for l in range(10):
            leafn+=1
            w=20+(leafn*7)%60; h=10+(leafn*5)%20
            extra=' flex=1' if leafn%3==0 else ''
            node(rid,'msz=%d,%d%s'%(w,h,extra))
print('scene bench_%d 800 max'%n); print('\n'.join(out)); print('end')
