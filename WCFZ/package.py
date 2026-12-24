from pathlib import Path
import io, tarfile, hashlib, json, zipfile

root = Path(__file__).resolve().parent
out = root / 'dist'
version = '1.0.10-test'

def tgz(entries):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w:gz') as t:
        for name, data, mode in entries:
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mode = mode
            info.uid = info.gid = 0
            info.mtime = 0
            t.addfile(info, io.BytesIO(data))
    return buf.getvalue()

control = f'''Package: local.wcfz
Name: WCFZ
Version: {version}
Architecture: iphoneos-arm64
Description: Unified native WeChat 8.0.81 enhancement tweak combining Chat Bubble Swipe, Float Window 8 & Mini-Program Swipe Float, and Native Moments Forward.
Maintainer: Local Build
Section: Tweaks
'''.encode()

plist = b'''<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Filter</key><dict><key>Executables</key><array><string>WeChat</string></array></dict></dict></plist>'''
(out / 'WCFZ.plist').write_bytes(plist)
lib = (out / 'WCFZ.dylib').read_bytes()

data = tgz([
    ('./Library/MobileSubstrate/DynamicLibraries/WCFZ.dylib', lib, 0o755),
    ('./Library/MobileSubstrate/DynamicLibraries/WCFZ.plist', plist, 0o644),
])
ct = tgz([('./control', control, 0o644)])

ar = bytearray(b'!<arch>\n')
for name, payload in [('debian-binary', b'2.0\n'), ('control.tar.gz', ct), ('data.tar.gz', data)]:
    h = f"{name+'/':<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(payload):<10}`\n".encode()
    assert len(h) == 60
    ar.extend(h)
    ar.extend(payload)
    if len(payload) % 2:
        ar.extend(b'\n')

deb_path = out / f'local.wcfz_{version}_iphoneos-arm64.deb'
deb_path.write_bytes(ar)
for f in [deb_path, out / 'WCFZ.dylib']:
    print(f.name, hashlib.sha256(f.read_bytes()).hexdigest())

zip_path = out / 'WCFZ-source.zip'
with zipfile.ZipFile(zip_path, 'w', zipfile.ZIP_DEFLATED) as z:
    for folder in ['Sources', 'Tests']:
        for f in sorted((root / folder).rglob('*')):
            if f.is_file():
                z.write(f, Path('WCFZ') / f.relative_to(root))
    for name in ['build.sh', 'package.py', 'README.md']:
        z.write(root / name, Path('WCFZ') / name)

manifest = {
    f.name: hashlib.sha256(f.read_bytes()).hexdigest()
    for f in [deb_path, out / 'WCFZ.dylib', zip_path, out / 'WCFZ.plist']
}
(out / 'SHA256.json').write_text(json.dumps(manifest, indent=2) + '\n')
