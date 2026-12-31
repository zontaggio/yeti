#!/bin/sh
# Builds the test app and runs it against a local server, with its own throwaway data folder.
set -e
cd "$(dirname "$0")"; [ -n "$NOBUILD" ] || ./build.sh tests >/dev/null # NOBUILD=1: test an app already built, on another Mac
W=$(mktemp -d); trap 'kill $SRV 2>/dev/null; rm -rf "$W"' EXIT
mkdir "$W/www" "$W/home"
python3 - "$W/www" <<'P'
import sys,os,json
d=sys.argv[1]
w=lambda n,t,b:open(f'{d}/{n}','w').write(f'<!doctype html><meta charset=utf-8><title>{t}</title>{b}')
w('one.html','One','<p>one</p>')
w('popup.html','Popup','<p>popup</p>')
w('form.html','Form','<textarea></textarea>')
w('long.html','Long','<script>addEventListener("message",e=>window.got=e.data)</script>'+''.join(f'<p id=p{i}>Paragraph number {i}: '+' '.join(f'word{i}x{j}' for j in range(90))+'</p>' for i in range(120)))
w('ads.html','Ads','<div class=sponsor>x</div><div class=keep>y</div><script src=banner-ad.js></script><script src=banner-ad-ok.js></script><script src=fine.js></script>')
w('banner-ad.html','Going','<p>going</p>')
for n,v in (('banner-ad','banner'),('banner-ad-ok','okay'),('fine','fine')): open(f'{d}/{n}.js','w').write(f'window.{v}=1')
open(f'{d}/filters.txt','w').write('[Adblock Plus 2.0]\n||googletagmanager.com^$third-party\n/banner-ad\n@@/banner-ad-ok.js\n##.sponsor\n##.keep\n127.0.0.1#@#.keep\n')
import sqlite3
s=os.path.dirname(d)+'/support'; c=f'{s}/Google/Chrome'; os.makedirs(c+'/Default'); os.makedirs(c+'/Profile 1'); os.makedirs(s+'/Arc')
q=sqlite3.connect(c+'/Default/History'); q.execute('CREATE TABLE urls(id INTEGER PRIMARY KEY,url LONGVARCHAR,title LONGVARCHAR,visit_count INTEGER,typed_count INTEGER,last_visit_time INTEGER,hidden INTEGER)')
for u,t,n,h in (('https://old.example/a','Old page',7,0),('https://hid.example/','Hidden',1,1),('chrome://settings','Settings',3,0)): q.execute('INSERT INTO urls(url,title,visit_count,typed_count,last_visit_time,hidden) VALUES(?,?,?,0,13400000000000000,?)',(u,t,n,h))
q.commit(); q.close()
url=lambda n,u:dict(type='url',name=n,url=u)
json.dump(dict(roots=dict(bookmark_bar=dict(type='folder',children=[url('Bar','https://bar.example/'),dict(type='folder',name='Deep',children=[url('Deep one','https://deep.example/'),url('Script','javascript:1')])]),other=dict(type='folder',children=[]),synced=dict(type='folder',children=[]))),open(c+'/Default/Bookmarks','w'))
json.dump(dict(roots={}),open(c+'/Profile 1/Bookmarks','w')); json.dump(dict(profile=dict(info_cache={'Default':dict(name='Home'),'Profile 1':dict(name='Work')})),open(c+'/Local State','w'))
tab=lambda i,u,t:[i,dict(id=i,title=None,childrenIds=[],data=dict(tab=dict(savedURL=u,savedTitle=t)))]
box=lambda i,k,kind,t=None:[i,dict(id=i,title=t,childrenIds=k,data={kind:{}})]
json.dump(dict(version=1,sidebar=dict(containers=[{'global':{}},dict(topAppsContainerIDs=[dict(default=True),'fav'],spaces=['s1',dict(id='s1',title='Studio',containerIDs=['unpinned','u1','pinned','p1'])],
  items=box('fav',['f1'],'itemContainer')+tab('f1','https://mail.example/','Mail')+box('p1',['t1','fo','sp'],'itemContainer')+tab('t1','https://board.example/','Board')+box('fo',['t2','fi'],'list','Docs')+tab('t2','https://spec.example/','Spec')+box('fi',['t3'],'list','Inner')+tab('t3','https://inner.example/','Inner page')+box('sp',['t4','t5'],'splitView')+tab('t4','https://left.example/','Left')+tab('t5','arc://settings','Settings')+box('u1',['t6'],'itemContainer')+tab('t6','https://today.example/','Today'))])),open(s+'/Arc/StorableSidebar.json','w'))
import wave,struct,math
w('sound.html','Sound','<audio loop src=t.wav></audio>')
with wave.open(f'{d}/t.wav','wb') as f: # a real tone, too quiet to hear
    f.setnchannels(1);f.setsampwidth(2);f.setframerate(22050);f.writeframes(b''.join(struct.pack('<h',int(40*math.sin(i/8))) for i in range(22050*4)))
import json,hashlib,stat
x=f'{d}/ext'; os.mkdir(x); W=lambda n,t:open(f'{x}/{n}','w').write(t)
W('manifest.json',json.dumps(dict(manifest_version=3,name='Test',version='1.0',permissions=['storage','nativeMessaging','notifications','tabs'],host_permissions=['http://127.0.0.1/*'],background=dict(service_worker='bg.js'),action=dict(default_popup='pop.html'),options_ui=dict(page='pop.html'),commands=dict(hi=dict(suggested_key=dict(default='Alt+Shift+J'),description='hi')),content_scripts=[dict(matches=['http://127.0.0.1/*'],js=['cs.js'])])))
W('bg.js',"""chrome.notifications.onClicked.addListener(()=>{});
chrome.commands.onCommand.addListener(c=>chrome.storage.local.set({cmd:c}));
chrome.runtime.onMessage.addListener((m,s,done)=>{
  if(m.ask=='native'){const p=chrome.runtime.connectNative('app.yeti.echo');p.onMessage.addListener(r=>done({r,id:chrome.runtime.id}));p.postMessage({hi:'café'});return true}
  if(m.ask=='once'){chrome.runtime.sendNativeMessage('app.yeti.echo',{one:1}).then(r=>done(r),e=>done({error:String(e)}));return true}
  if(m.ask=='foreign'){chrome.runtime.sendNativeMessage('app.yeti.foreign',{one:1}).then(r=>done(r),e=>done({error:String(e)}));return true}
  if(m.ask=='tabs'){chrome.tabs.query({}).then(t=>done(t.length));return true}
  if(m.ask=='cmd'){chrome.storage.local.get('cmd').then(v=>done(v.cmd));return true}});""")
W('cs.js',"addEventListener('ask',async e=>{const r=await chrome.runtime.sendMessage({ask:e.detail});document.documentElement.setAttribute('r-'+e.detail,JSON.stringify(r))});document.documentElement.setAttribute('ext','yes')")
W('pop.html','<!doctype html><html><head><title>Options</title></head><body style="width:200px">hi<script src=pop.js></script></body></html>'); W('pop.js','document.body.append(chrome.runtime.id)')
xid=''.join(chr(97+int(c,16)) for c in hashlib.sha256(x.encode()).hexdigest()[:32])
h=os.path.dirname(d)+'/home/NativeMessagingHosts'; os.makedirs(h); echo=h+'/echo.py'
open(echo,'w').write("""#!/usr/bin/python3
import sys,struct,json
while True:
    n=sys.stdin.buffer.read(4)
    if len(n)<4: break
    m=json.loads(sys.stdin.buffer.read(struct.unpack('<I',n)[0])); o=json.dumps({'echo':m,'origin':sys.argv[1]}).encode()
    sys.stdout.buffer.write(struct.pack('<I',len(o))+o); sys.stdout.buffer.flush()
"""); os.chmod(echo,0o755)
for n,o in (('app.yeti.echo',xid),('app.yeti.foreign','a'*32)): json.dump(dict(name=n,type='stdio',path=echo,allowed_origins=[f'chrome-extension://{o}/']),open(f'{h}/{n}.json','w'))
open(f'{d}/file.zip','wb').write(os.urandom(5000))
P
PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
python3 -m http.server "$PORT" --bind 127.0.0.1 -d "$W/www" >/dev/null 2>&1 & SRV=$!
sleep 0.5
# A link clicked in another app, with Yeti closed: macOS starts it and hands over the link
mkdir "$W/cold"; open -n --env YETI_HOME="$W/cold" --env COLD="$W/link" --env YETI_FILTERS=none -a "$PWD/build/YetiTests.app" "http://127.0.0.1:$PORT/one.html"
for i in 1 2 3 4 5 6 7 8 9 10; do [ -f "$W/link" ] && break; sleep 1; done
[ "$(cat "$W/link" 2>/dev/null)" = "http://127.0.0.1:$PORT/one.html" ] && echo "ok    a link clicked elsewhere starts the closed app" || { echo "FAIL  a link clicked elsewhere with the app closed"; exit 1; }
YETI_FILTERS="http://127.0.0.1:$PORT/filters.txt" YETI_HOME="$W/home" SUPPORT="$W/support" WWW="$W/www" PORT=$PORT perl -e 'alarm 400; exec @ARGV' build/YetiTests.app/Contents/MacOS/Yeti
