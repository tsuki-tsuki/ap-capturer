"""Actual Rosetta Wine connected-sendmsg regression, entirely local and isolated.

Requires the local CrossOver runner and x86_64-w64-mingw32-gcc. Uses its own
throwaway Wine prefix and test-only compiled scope; production policy is unchanged.
No real game is started and no remote server is contacted.
"""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import threading
import time

project = Path(__file__).resolve().parents[2]
runner = Path(os.environ['NOTPROTON_CROSSOVER_ROOT']).expanduser().resolve()
wine = runner / 'lib/wine/x86_64-unix/wine'
server_binary = runner / 'bin/wineserver-x86'
route = subprocess.check_output(['route', '-n', 'get', 'default'], text=True)
interface = next(line.split(':', 1)[1].strip() for line in route.splitlines() if 'interface:' in line)
local_ip = subprocess.check_output(['ipconfig', 'getifaddr', interface], text=True).strip()
root = Path(tempfile.mkdtemp(prefix='ap-wine-udp-', dir='/private/tmp')).resolve()
controller = root / 'AP Capture.app/Contents/MacOS/APCapture'
controller.parent.mkdir(parents=True)
shutil.copytree(project / 'plugin', root / 'plugin')
shutil.copytree(project / 'include', root / 'include')
image = 'Z:' + str(root / 'AzurPromiliaJP.exe').replace('/', '\\')
config = root / 'target.json'
config.write_text(json.dumps({'appId': 424242, 'winePrefix': str(root / 'prefix'), 'gameImage': image}))
subprocess.run(['python3', str(project / 'plugin/configure.py'), str(config), str(root / 'generated')], check=True)
subprocess.run(['xcrun', 'clang', '-arch', 'x86_64', '-mmacosx-version-min=15.0', '-std=c17', '-O2',
                '-I' + str(root / 'generated'), '-dynamiclib', *[str(root / 'plugin' / name) for name in ['shim.c', 'session.c', 'control.c']],
                str(project / 'target/x86_64-apple-darwin/release/libap_capture.a'), '-framework', 'Security',
                '-framework', 'SystemConfiguration', '-framework', 'CoreFoundation', '-lresolv', '-liconv',
                '-o', str(root / 'ap-capture.dylib')], check=True)
subprocess.run(['codesign', '--force', '--sign', '-', str(root / 'ap-capture.dylib')], check=True)
subprocess.run(['x86_64-w64-mingw32-gcc', str(project / 'plugin/tests/wine-udp-client.c'),
                '-lws2_32', '-o', str(root / 'AzurPromiliaJP.exe')], check=True)
subprocess.run(['xcrun', 'clang', str(project / 'plugin/tests/wine-udp-controller.c'), '-o', str(controller)], check=True)
env = dict(os.environ, CX_ROOT=str(runner), WINEPREFIX=str(root / 'prefix'),
           WINESERVER=str(server_binary), WINEDLLOVERRIDES='mscoree,mshtml=', WINEDEBUG='-all')
env.pop('DYLD_INSERT_LIBRARIES', None)
process = None
server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
server.bind((local_ip, 32001))
server.settimeout(1)
received = []
finished = threading.Event()
def echo():
    while not finished.is_set():
        try:
            data, address = server.recvfrom(65536)
        except socket.timeout:
            continue
        received.append(data)
        server.sendto(data, address)
thread = threading.Thread(target=echo, daemon=True)
thread.start()
try:
    with (root / 'boot.log').open('w') as log:
        subprocess.run([str(wine), 'wineboot', '-u'], env=env, stdout=log, stderr=log, timeout=100, check=True)
    directory = Path(subprocess.check_output(['getconf', 'DARWIN_USER_TEMP_DIR'], text=True).strip()) / f'ap-capture-{os.getuid()}'
    env.update(AP_CAPTURE_LOCAL_PLUGIN='1', STEAM_COMPAT_APP_ID='0', SteamAppId='424242',
               SteamGameId='1822105549144064', DYLD_INSERT_LIBRARIES=str(root / 'ap-capture.dylib'))
    with (root / 'stdout').open('w') as output, (root / 'stderr').open('w') as errors:
        process = subprocess.Popen([str(wine), str(root / 'AzurPromiliaJP.exe'), local_ip], env=env, stdout=output, stderr=errors)
        deadline = time.monotonic() + 30
        path = None
        while time.monotonic() < deadline and process.poll() is None:
            candidates = list(directory.glob(f'{process.pid}-*.sock'))
            if len(candidates) == 1:
                path = candidates[0]
                break
            time.sleep(.1)
        assert path, f'No isolated test control socket; see {root}'
        def request(op):
            reply = subprocess.check_output([str(controller), str(path), str(op)], text=True, timeout=5)
            status, _, body = reply.partition(' ')
            assert status == '0', reply
            return json.loads(body) if body.strip() else None
        request(1)
        saw_relay = False
        for _ in range(15):
            if process.poll() is not None:
                break
            state = request(4)
            saw_relay |= state['relaying']
            time.sleep(.5)
        process.wait(timeout=12)
    output = (root / 'stdout').read_text()
    assert process.returncode == 0, f'Client failed: {output}; see {root}'
    assert saw_relay and len(received) == 8 and output.count('RECV 5 ') == 8, f'UDP relay failed: {output}; see {root}'
    print('Actual Rosetta Wine: 8 connected Winsock sends and replies passed through the local relay')
finally:
    if process and process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)
    stop_env = dict(env)
    stop_env.pop('DYLD_INSERT_LIBRARIES', None)
    subprocess.run([str(server_binary), '-k'], env=stop_env, timeout=10, check=False)
    finished.set()
    thread.join(timeout=2)
    server.close()
    print(f'Isolated test artifacts: {root}')
