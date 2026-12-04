from pathlib import Path
import io,tarfile,hashlib,json,zipfile,re
root=Path(__file__).resolve().parent
out=root/'dist'
version=re.search(r'^#define BSS_VERSION @"([^"]+)"$',(root/'Sources/BSVersion.h').read_text(),re.M).group(1)
def tgz(entries):
    buf=io.BytesIO()
    with tarfile.open(fileobj=buf,mode='w:gz') as t:
        for name,data,mode in entries:
            info=tarfile.TarInfo(name);info.size=len(data);info.mode=mode;info.uid=info.gid=0;info.mtime=0;t.addfile(info,io.BytesIO(data))
    return buf.getvalue()
control=f'''Package: local.bubbleswipe
Name: BubbleSwipe
Version: {version}
Architecture: iphoneos-arm64
Description: Independent swipe gestures and persistent settings for WeChat 8.0.79. Device testing required.
Maintainer: Local Build
Section: Tweaks
'''.encode()
plist=b'''<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Filter</key><dict><key>Executables</key><array><string>WeChat</string></array><key>Classes</key><array><string>CommonMessageCellView</string></array></dict></dict></plist>'''
(out/'BubbleSwipe.plist').write_bytes(plist)
lib=(out/'BubbleSwipe.dylib').read_bytes()
data=tgz([('./Library/MobileSubstrate/DynamicLibraries/BubbleSwipe.dylib',lib,0o755),('./Library/MobileSubstrate/DynamicLibraries/BubbleSwipe.plist',plist,0o644)])
ct=tgz([('./control',control,0o644)])
ar=bytearray(b'!<arch>\n')
for name,payload in [('debian-binary',b'2.0\n'),('control.tar.gz',ct),('data.tar.gz',data)]:
    h=f"{name+'/':<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(payload):<10}`\n".encode();assert len(h)==60;ar.extend(h);ar.extend(payload)
    if len(payload)%2:ar.extend(b'\n')
p=out/f'气泡滑动_{version.split("-")[0]}.deb';p.write_bytes(ar)
for f in [p,out/'BubbleSwipe.dylib']:
    print(f.name,hashlib.sha256(f.read_bytes()).hexdigest())

with zipfile.ZipFile(out/'BubbleSwipe-source.zip','w',zipfile.ZIP_DEFLATED) as z:
    for name in ['Sources','Tests']:
        for f in sorted((root/name).rglob('*')):
            if f.is_file(): z.write(f,Path('BubbleSwipe')/f.relative_to(root))
    for name in ['build.sh','package.py','README.md','READING_RETURN.md']:
        z.write(root/name,Path('BubbleSwipe')/name)
manifest={f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in [p,out/'BubbleSwipe.dylib',out/'BubbleSwipe-source.zip',out/'BubbleSwipe.plist']}
(out/'SHA256.json').write_text(json.dumps(manifest,indent=2)+'\n')
