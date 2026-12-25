import os, pathlib, subprocess, sys, select
root=pathlib.Path(sys.argv[1]).resolve()
env=dict(os.environ, AP_CAPTURE_LOCAL_PLUGIN='1', STEAM_COMPAT_APP_ID='0', SteamAppId='424242',
         SteamGameId='1822105549144064', WINEPREFIX='/private/tmp/ap-capture-fixture/pfx')
args=[str(root/'server-fixture'),str(root/'fake-unix/ntdll.so'),str(root/'ap-capture.dylib'),str(root/'npload.so'),'--serve']
servers=[]
def start():
    server=subprocess.Popen(args,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    servers.append(server)
    assert select.select([server.stdout],[],[],8)[0], 'fixture did not become ready'
    ready=server.stdout.readline().strip()
    assert ready.startswith('READY '),ready
    return server
try:
    server=start()
    client=str(root/'AP Capture.app/Contents/MacOS/APCapture')
    subprocess.run([client,str(server.pid)],check=True,timeout=15)
    start()
    subprocess.run([client,'--ambiguous'],check=True,timeout=15)
finally:
    for server in servers:
        try:
            server.stdin.write('\n');server.stdin.flush();server.wait(timeout=5)
        except (BrokenPipeError,subprocess.TimeoutExpired):
            server.terminate();server.wait(timeout=5)
