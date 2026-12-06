from pathlib import Path
import io,tarfile,hashlib,json,zipfile,re
root=Path(__file__).resolve().parent
out=root/'dist'
version='0.1.4-test'
def tgz(entries):
    buf=io.BytesIO()
    with tarfile.open(fileobj=buf,mode='w:gz') as t:
        for name,data,mode in entries:
            info=tarfile.TarInfo(name);info.size=len(data);info.mode=mode;info.uid=info.gid=0;info.mtime=0;t.addfile(info,io.BytesIO(data))
    return buf.getvalue()
control=f'''Package: local.floateight
Name: FloatEight
Version: {version}
Architecture: iphoneos-arm64
Description: Native content floating window capacity 8 for WeChat 8.0.79+ (including 8.0.81), mini-program corner swipe floats; device testing required.
Maintainer: Local Build
Section: Tweaks
'''.encode()
plist=b'''<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Filter</key><dict><key>Executables</key><array><string>WeChat</string></array></dict></dict></plist>'''
(out/'FloatEight.plist').write_bytes(plist)
lib=(out/'FloatEight.dylib').read_bytes()
data=tgz([('./Library/MobileSubstrate/DynamicLibraries/FloatEight.dylib',lib,0o755),('./Library/MobileSubstrate/DynamicLibraries/FloatEight.plist',plist,0o644)])
ct=tgz([('./control',control,0o644)])
ar=bytearray(b'!<arch>\n')
for name,payload in [('debian-binary',b'2.0\n'),('control.tar.gz',ct),('data.tar.gz',data)]:
    h=f"{name+'/':<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(payload):<10}`\n".encode();assert len(h)==60;ar.extend(h);ar.extend(payload)
    if len(payload)%2:ar.extend(b'\n')
p=out/f'local.floateight_{version}_iphoneos-arm64.deb';p.write_bytes(ar)
for f in [p,out/'FloatEight.dylib']:
    print(f.name,hashlib.sha256(f.read_bytes()).hexdigest())

with zipfile.ZipFile(out/'FloatEight-source.zip','w',zipfile.ZIP_DEFLATED) as z:
    for name in ['Sources','Tests']:
        for f in sorted((root/name).rglob('*')):
            if f.is_file(): z.write(f,Path('FloatEight')/f.relative_to(root))
    for name in ['build.sh','package.py','README.md','RECOVERY.md']:
        z.write(root/name,Path('FloatEight')/name)
manifest={f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in [p,out/'FloatEight.dylib',out/'FloatEight-source.zip',out/'FloatEight.plist']}
(out/'SHA256.json').write_text(json.dumps(manifest,indent=2)+'\n')
