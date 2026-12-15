"""Generate an exact local capture scope. Never commit a real target config."""
import argparse
import json
from pathlib import Path
import re

parser = argparse.ArgumentParser()
parser.add_argument('config', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
target = json.loads(args.config.read_text())
appid = target.get('appId')
prefix = target.get('winePrefix', '')
image = target.get('gameImage', '')
if type(appid) is not int or not 0 < appid <= 0xffffffff:
    parser.error('appId must be the nonzero Steam shortcut AppID')
if not isinstance(prefix, str) or not prefix.startswith('/') or any(ord(c) < 32 for c in prefix):
    parser.error('winePrefix must be an absolute native path')
if not isinstance(image, str) or not re.match(r'^[A-Za-z]:[\\/]', image) or any(ord(c) < 32 or ord(c) > 127 for c in image):
    parser.error('gameImage must be an absolute ASCII Windows path')
if image.replace('/', '\\').rsplit('\\', 1)[-1].lower() != 'azurpromiliajp.exe':
    parser.error('only the Azur Promilia JP game executable is supported')
args.output.mkdir(parents=True, exist_ok=True)
header = '#include <stdint.h>\n#define AP_APPID ' + json.dumps(str(appid))
header += f'\n#define AP_APPID_ID UINT64_C({appid})\n'
header += '#define AP_GAME_IMAGE ' + json.dumps(image) + '\n#define AP_PREFIX ' + json.dumps(prefix, ensure_ascii=False) + '\n'
(args.output / 'ap_capture_target.h').write_text(header)
(args.output / 'CaptureTarget.json').write_text(json.dumps({'appId': appid}) + '\n')
template = (Path(__file__).parent / '46-ap-capture-local.conf.in').read_text()
(args.output / '46-ap-capture-local.conf').write_text(template.replace('@APP_ID@', str(appid)))
print('Generated exact capture scope; personal target values are kept in ignored build files.')
