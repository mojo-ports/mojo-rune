import random, sys, glob, re
random.seed(int(sys.argv[4]) if len(sys.argv)>4 else 80)
UP="upstream/src/crates/rune-markdown/"
def lits(src):
    out=[];i=0;n=len(src)
    while i<n:
        c=src[i]
        if src.startswith('//',i):
            j=src.find('\n',i); i=n if j<0 else j; continue
        if c=='r' and re.match(r'r#*"',src[i:i+8]) and (i==0 or not (src[i-1].isalnum() or src[i-1]=='_')):
            m=re.match(r'r(#*)"',src[i:]); h=m.group(1); st=i+len(m.group(0)); end=src.find('"'+h,st)
            out.append(src[st:end]); i=end+1+len(h); continue
        if c=='"':
            j=i+1;buf=[]
            while j<n and src[j]!='"':
                if src[j]=='\\':
                    d=src[j+1]
                    if d=='n':buf.append('\n');j+=2
                    elif d=='t':buf.append('\t');j+=2
                    elif d=='r':buf.append('\r');j+=2
                    elif d=='0':buf.append('\0');j+=2
                    elif d in '\\"\'':buf.append(d);j+=2
                    elif d=='x':buf.append(chr(int(src[j+2:j+4],16)));j+=4
                    elif d=='u':
                        k=src.find('}',j);buf.append(chr(int(src[j+3:k],16)));j=k+1
                    elif d=='\n':
                        j+=2
                        while j<n and src[j] in ' \t\n':j+=1
                    else: j+=2
                else: buf.append(src[j]);j+=1
            out.append(''.join(buf)); i=j+1; continue
        if c=="'" and i+2<n and src[i+2]=="'" :
            i+=3;continue
        if c=="'" and src[i+1]=='\\':
            j=src.find("'",i+2); i=j+1; continue
        i+=1
    return out
pool=set()
for f in glob.glob(UP+"tests/*.rs")+glob.glob(UP+"src/**/*tests.rs",recursive=True)+glob.glob(UP+"src/*tests.rs")+glob.glob(UP+"src/**/fast_tests.rs",recursive=True):
    for s in lits(open(f).read()):
        if 0<len(s)<4000: pool.add(s)
upstream=sorted(pool)
hand=r'''# Foo
Foo *bar*
=========

Foo *bar*
---------
- a
- b

1. a
2. b

* a

  b
* c
> quote
> more
>
> - list
```rust
fn main() {}
```
~~~ info "x"
code
~~~
    indented code
    more

\t tab code
<div>
html
</div>

<!-- comment -->
<?php echo ?>
<![CDATA[ x ]]>
<!DOCTYPE html>
<pre>
a

b
</pre>
***
---
___
- - -
[foo]: /url "title"

[foo]
[Foo][]
[bar][foo]
![img](/a.png "t")
[link](</my url> 'title')
[a](b(c)d)
<http://example.com>
<foo@bar.example.com>
<a href="x">inline</a>
`code` and ``co`de`` and ` a `
a  
b\
c
*emph* **strong** ***both*** _a_ __b__ *a**b*
~~strike~~ ~one~ ~~~three~~~
| a | b |
|---|:-:|
| 1 | 2 |
| 3 |

a | b
--|--
1 | 2
- [ ] todo
- [x] done
- [X] Done
http://example.com and www.example.org/path?q=1. https://a.b/c_(d)
> [!NOTE]
> text
> [!warning]
$x^2$ and $$y$$
$$
block
$$
Footnote[^1]

[^1]: The note
    continued
# Heading {#id .cls key=val k2="v 2"}
a...b -- c --- d ---- e
&amp; &copy; &#35; &#x22; &unknown; &#0;
\*not emph\* \\ \a
[a]: <b> 'c'
[b]:
  /url
  "multi
  line"
> a
b
- a
   - b
      - c
1) a
10) b
-
  foo
-

  bar
* * *
a
***
b
Setext
===
> # h
> ---
- a
> b
```
unclosed
 ```
 x
 ```
<table><tr><td>
x
</td></tr></table>
<a
b>
| a |
|---|
| \| x |
| `a|b` |
|a|b|c|
|-|-|
|1|
'''.split('\n')
frags=['# h','## h ##','> ','>','- ','* ','+ ','1. ','2) ','    ','\t','```','~~~','---','***','===','___','[a]: /u "t"','[a]','[a][b]','![i](u)','*','**','_','~~','`','``','<b>','</b>','<!--','-->','<http://x.y>','|a|b|','|-|-|','|---|:-:|','foo','bar baz','&amp;','\\','  ','$','$$','[^n]','[^n]: x','- [ ] t','- [x] t','www.a.b','http://a.b/c','[!NOTE]','{#i .c}','<div>','</div>','<pre>','</pre>','','','x'*3,'é','日本','。','"','\'','(',')','[',']','!','.','...','--','\u00a0','\u3000']
cases=[]
for s in upstream: cases.append(s)
for s in hand: cases.append(s)
hb='\n'.join(hand)
for k in range(0,len(hand),3): cases.append('\n'.join(hand[k:k+5]))
cases.append(hb)
cases.append(hb.replace('\n','\r\n'))
cases.append(hb.replace('\n','\r'))
def gen(maxlines):
    ls=[]
    for _ in range(random.randint(1,maxlines)):
        ls.append(''.join(random.choice(frags) + random.choice(['',' ',' ','']) for _ in range(random.randint(0,4))))
    nl=random.choice(['\n','\n','\n','\r\n','\r'])
    return nl.join(ls)+random.choice(['','\n',nl])
for _ in range(int(sys.argv[1])): cases.append(gen(8))
def mut(s):
    cs=list(s)
    for _ in range(random.randint(1,4)):
        op=random.random()
        if not cs: cs.append('x')
        p=random.randrange(len(cs)+1)
        if op<0.4: cs.insert(p,random.choice(frags))
        elif op<0.7 and p<len(cs): del cs[p]
        else:
            if p<len(cs): cs[p]=random.choice(['*','_','`','[',']','(',')','<','>','|','\n','\t',' ','\\','&',';','#','!','~','$'])
    return ''.join(cs)
base=cases[:]
for _ in range(int(sys.argv[2])): cases.append(mut(random.choice(base)))
optsets=[0,8|2|16, 2|4|8|16|32|64|1024|2048|4096, (2|4|8|16|32|64|1024|2048|4096)|8192|16384, 2|16384|8192, 1024|8, 2048, 4096|32, 4]
out=open(sys.argv[3],'w')
n=0
for s in cases:
    h=s.encode('utf-8').hex()
    # mode 0 with several option sets
    ops=random.sample(optsets,3)
    if len(s)<200: ops=optsets
    for o in ops:
        out.write("0 %d 0 %s\n"%(o,h)); n+=1
    o=random.choice(optsets)
    out.write("1 %d %d %s\n"%(o,random.choice([1,2,3,5]),h)); n+=1
    out.write("2 %d 0 %s\n"%(random.choice(optsets),h)); n+=1
    out.write("4 %d 0 %s\n"%(random.choice(optsets),h)); n+=1
    if '|' in s: out.write("3 %d %d %s\n"%(random.choice(optsets)|2,random.choice([1,128]),h)); n+=1
print(len(cases),n,len(upstream),file=sys.stderr)
