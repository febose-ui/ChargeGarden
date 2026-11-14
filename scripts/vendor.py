from pathlib import Path
import re, urllib.request, urllib.parse, hashlib, concurrent.futures, subprocess
root=Path(__file__).resolve().parent.parent
html=Path('/tmp/aldente-reference.html').read_text()
# Remove telemetry and remote form integrations from the local reproduction.
html=re.sub(r'<script\b[^>]*src=[\"\'][^\"\']*(?:googletagmanager|google-site-kit|mailin)[^\"\']*[\"\'][^>]*>.*?</script>', '', html, flags=re.S|re.I)
base='https://apphousekitchen.com'
pattern=r'(?:https?:)?//apphousekitchen\.com/[^\s\"\'<>\)\\]+'
urls=set(re.findall(pattern,html))
urls={u for u in urls if '/wp-content/' in u or '/wp-includes/' in u}
mapping={}
def fetch(u):
 full='https:'+u if u.startswith('//') else u
 ext=Path(urllib.parse.urlparse(full).path).suffix
 name=hashlib.sha256(full.encode()).hexdigest()[:16]+ext
 try:
  data=subprocess.check_output(['curl','-f','-L','-s','--max-time','30',full])
  (root/'assets'/name).write_bytes(data)
  return u,name,data
 except Exception as e: print('FAILED',full,str(e));return u,None,None
pending=urls
for depth in range(4):
 if not pending: break
 results=list(concurrent.futures.ThreadPoolExecutor(max_workers=16).map(fetch,pending))
 nexturls=set()
 for u,name,data in results:
  if name:
   mapping[u]='/assets/'+name
   if name.endswith('.css'):
    css=data.decode(errors='replace')
    for ref in re.findall(r'url\([\"\']?([^\)\"\']+)',css):
     if not ref.startswith('data:'):
      full=urllib.parse.urljoin('https:'+u if u.startswith('//') else u,ref)
      if full not in mapping: nexturls.add(full)
 pending=nexturls-set(mapping)
# CSS references are relative to their source URL.
for u,local in mapping.items():
 if local.endswith('.css'):
  path=root/local.lstrip('/')
  css=path.read_text(errors='replace')
  def sub(m):
   ref=m.group(1);full=urllib.parse.urljoin('https:'+u if u.startswith('//') else u,ref)
   return 'url("'+mapping.get(full,full)+'")'
  css=re.sub(r'url\([\"\']?([^\)\"\']+)[\"\']?\)',sub,css)
  path.write_text(css)
for u in sorted(mapping,key=len,reverse=True):html=html.replace(u,mapping[u])
(root/'index.html').write_text(html)
print('Vendored',len(mapping),'assets; HTML',len(html),'bytes')
