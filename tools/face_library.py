"""Sets the wound bar angle of every model in teams/ and custom/ from facing.json and
updates the hashes in both index files. Safe to run again."""
import json,glob,hashlib,os,re,sys,collections
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__))).replace(os.sep,'/')+'/';sys.path.insert(0,R+'tools');import facing
sha=lambda s:hashlib.sha256(s.encode()).hexdigest()[:12]
D=lambda x:json.dumps(x,ensure_ascii=False,separators=(',',':'))
C=collections.Counter();H={}
def ap(o):
    if 'uiAngle' in (o.get('LuaScriptState')or''):
        s=o['LuaScriptState'];a=facing.ui_angle(o,None);assert a is not None,o['Nickname']
        t,n=re.subn(r'"uiAngle":\s*-?[\d.e+-]+','"uiAngle":%d'%a,s);assert n==1
        C[(round(json.loads(s)['uiAngle']),a)]+=1;o['LuaScriptState']=t
    for c in (o.get('States')or{}).values():ap(c)
for p in sorted(glob.glob(R+'teams/*.json')+glob.glob(R+'custom/*-models.json')):
    s=open(p,newline='',encoding='utf-8').read();t=json.loads(s);new=s;n=0
    end=s[len(s.rstrip()):]
    if D(t)+end!=s:print('format differs',p);break
    for x in t['sets']:
        for m in x['models']:
            o=json.loads(m['json']);assert D(o)==m['json'],p;ap(o);m['json']=D(o)
    new=D(t)+end
    if new!=s:
        H[sha(s)]=sha(new);open(p,'w',newline='',encoding='utf-8').write(new)
print(C,len(H))
tot=0
for f in [R+'index.json']+glob.glob(R+'custom/index*.json')+glob.glob(R+'custom/list*.json'):
    s=open(f,newline='',encoding='utf-8').read();o=s
    for a,b in H.items():
        k=s.count(a);tot+=k;s=s.replace(a,b)
    open(f,'w',newline='',encoding='utf-8').write(s);print(f,s!=o)
print('hashes replaced',tot,'of',len(H))
import split_sets
split_sets.refresh()
split_sets.refresh(custom=True)
