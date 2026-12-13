"""bump.py <version> <what (roadmap)> <hero pill> <guide bullet>: version, roadmap row, guide, landing pill and footer."""
import re,sys
v,what,pill,bullet=sys.argv[1:5]; short=v[:-2] if v.endswith('.0') else v; short=short[:-2] if short.endswith('.0') else short
def rw(p,f):
    s=open(p).read(); n=f(s); assert n!=s,p; open(p,'w').write(n)
def plist(s):
    s=re.sub(r'(CFBundleShortVersionString</key>\s*<string>)[^<]+',r'\g<1>'+v,s)
    return re.sub(r'(CFBundleVersion</key>\s*<string>)(\d+)',lambda m:m[1]+str(int(m[2])+1),s)
rw('Resources/Info.plist',plist)
def road(s):
    i=s.index('\n\n## Toward v100'); return s[:i]+f'\n| {v} | {what} | done |'+s[i:]
rw('docs/roadmap.md',road)
rw('docs/guide.md',lambda s:s.replace('- **Tabs in any pane.**',bullet+'\n- **Tabs in any pane.**',1))
def site(s):
    s=re.sub(r'(<a class="news" href="[^"]*">)New in jmux [^<]*',lambda m:m[1]+f'New in jmux {short}: {pill} ',s)
    return re.sub(r'jmux \d+\.\d+\.\d+ (<span class="d">)',f'jmux {v} \\1',s)
rw('site/index.html',site)
