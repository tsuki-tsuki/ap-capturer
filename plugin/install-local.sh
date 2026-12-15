#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Only a local install. No publishing, Steam edits, global plugin defaults, or
# installation into /Applications; enable this row only in the target shortcut.
python3 - "$PWD" <<'PY'
from pathlib import Path
import os,shutil,subprocess,sys,tempfile,time
root=Path(sys.argv[1]); source=root/'dist/notproton-local'
assert os.getuid()!=0,'Run as your own user, never sudo'
for item in ['ap-capture.dylib','AP Capture.app','46-ap-capture-local.conf']:
    assert (source/item).exists(),f'Build first: missing {item}'
subprocess.run(['codesign','--verify','--strict',str(source/'ap-capture.dylib')],check=True)
subprocess.run(['codesign','--verify','--deep','--strict',str(source/'AP Capture.app')],check=True)
support=Path.home()/'Library/Application Support/notproton'
assert (support/'plugin-host.dylib').is_file(),'Install NotProton with plugin-host support first'
plugins=support/'plugins'; plugins.mkdir(parents=True,exist_ok=True)
destination=plugins/'ap-capture'; descriptor=plugins/'46-ap-capture-local.conf'
backup=root/'dist/local-install-backups'/time.strftime('%Y%m%d-%H%M%S')
if destination.exists() or descriptor.exists():
    backup.mkdir(parents=True,exist_ok=True)
    if destination.exists():shutil.copytree(destination,backup/'ap-capture')
    if descriptor.exists():shutil.copy2(descriptor,backup/descriptor.name)
stage=Path(tempfile.mkdtemp(prefix='.ap-capture-install-',dir=plugins))
try:
    shutil.copy2(source/'ap-capture.dylib',stage/'ap-capture.dylib')
    shutil.copytree(source/'AP Capture.app',stage/'AP Capture.app')
    if destination.exists():shutil.rmtree(destination)
    stage.rename(destination)
    temp=plugins/'.46-ap-capture-local.conf.tmp'
    shutil.copy2(source/'46-ap-capture-local.conf',temp);os.replace(temp,descriptor)
finally:
    if stage.exists():shutil.rmtree(stage)
# Refresh only this app's registration after replacing an older iconless bundle.
registrar=Path('/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister')
if registrar.exists():
    subprocess.run([str(registrar),'-f',str(destination/'AP Capture.app')],check=True)
os.utime(destination/'AP Capture.app',None)
print('Installed local-only plugin and controller for the configured Azur Promilia shortcut.')
print(destination/'AP Capture.app')
print('Enable the local capture row ONLY for Azur Promilia in the per-game plugin settings, then restart the game.')
print('No global plugin defaults or Steam shortcut options were changed.')
PY
