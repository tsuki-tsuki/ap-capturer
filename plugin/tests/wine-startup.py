"""Read-only startup regression against the actual local Wine runner.

--version exits before Wine initializes a prefix or starts a Windows program.
The pre-fix plugin crashed this command during the ntdll image callback.
"""
import os
from pathlib import Path
import subprocess

project=Path(__file__).resolve().parents[2]
runner=Path(os.environ['NOTPROTON_CROSSOVER_ROOT']).expanduser().resolve()
plugin=project/'dist/plugin-tests/x86_64/ap-capture.dylib'
assert plugin.is_file(), 'Run plugin/test.sh first'
environment=dict(os.environ,CX_ROOT=str(runner),
    WINEPREFIX='/private/tmp/ap-capture-fixture/pfx',
    STEAM_COMPAT_APP_ID='0',SteamAppId='424242',SteamGameId='1822105549144064',
    AP_CAPTURE_LOCAL_PLUGIN='1')
for architecture,relative in [('Rosetta','lib/wine/x86_64-unix/wine'),('arm64','lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine')]:
    wine=runner/relative
    assert wine.is_file(),f'Missing local runner: {wine}'
    outputs=[]
    observed=False
    for injected in [False,True]:
        env=dict(environment)
        env.pop('DYLD_INSERT_LIBRARIES',None)
        env.pop('DYLD_PRINT_LIBRARIES',None)
        if injected:
            env['DYLD_INSERT_LIBRARIES']=str(plugin)
            env['DYLD_PRINT_LIBRARIES']='1'
        run=subprocess.run([str(wine),'--version'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,timeout=15)
        assert run.returncode==0,f'{architecture} injected={injected} exit={run.returncode}: {run.stderr[-1000:]}'
        if injected:
            observed=str(plugin) in run.stderr
            if architecture=='Rosetta':
                assert observed,'Rosetta plugin was not observed loading; not a valid injection test'
        outputs.append(run.stdout.strip())
    assert outputs[0]==outputs[1],f'{architecture}: version output changed'
    if observed:
        print(f'{architecture}: actual Wine --version succeeds with the plugin loaded')
    else:
        print(f'{architecture}: --version ignores DYLD injection; actual late-load validation remains separate')
