struct Icon { name:&'static str, view:f32, body:&'static str }
enum Source { Static(usize,Icon), Dynamic(u64,&'static str,f32,&'static str) }
impl Source {
 fn is_static(&self)->bool { matches!(self,Self::Static(..)) }
 fn same(&self,other:&Self)->bool { match (self,other) { (Self::Static(a,_),Self::Static(b,_))=>a==b,(Self::Dynamic(a,..),Self::Dynamic(b,..))=>a==b,_=>false } }
 fn cache(&self)->(u8,u64) { match self { Self::Static(a,_) => (0,*a as u64),Self::Dynamic(id,..)=>(1,*id) } }
 fn fields(&self)->(&str,f32,&str) { match self {Self::Static(_,i)=>(i.name,i.view,i.body),Self::Dynamic(_,n,v,b)=>(n,*v,b)} }
}
fn main(){
 let s=Source::Static(77,Icon{name:"catalog",view:16.0,body:"<path/>"});let ss=Source::Static(77,Icon{name:"copy",view:24.0,body:"<circle/>"});
 let d=Source::Dynamic(9,"runtime",24.0,"<path/>");let dd=Source::Dynamic(9,"copy",20.0,"<circle/>");
 for (label,x,y) in [("static",&s,&ss),("dynamic",&d,&dd)] { let (name,view,body)=x.fields();let (tag,key)=x.cache();println!("{label} {} {} {} {tag} {key} {name} {view:.1} {body} 1",x.is_static() as u8,(!x.is_static()) as u8,x.same(y) as u8); }
}
