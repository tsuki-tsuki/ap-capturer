"""Scope validation must fail closed before generating a build target."""
import json
from pathlib import Path
import subprocess
import tempfile

project = Path(__file__).resolve().parents[2]
fixture = json.loads((project / 'plugin/tests/target.json').read_text())
with tempfile.TemporaryDirectory(prefix='ap-scope-test-') as directory:
    root = Path(directory)
    def generate(config):
        (root / 'target.json').write_text(json.dumps(config))
        return subprocess.run(['python3', str(project / 'plugin/configure.py'),
                               str(root / 'target.json'), str(root / 'generated')], capture_output=True)
    assert generate(fixture).returncode == 0
    assert json.loads((root / 'generated/CaptureTarget.json').read_text()) == {'appId': fixture['appId']}
    assert f'apps = {fixture["appId"]}' in (root / 'generated/46-ap-capture-local.conf').read_text()
    for invalid in [dict(fixture, appId=0), dict(fixture, appId=True),
                    dict(fixture, appId=2**32), dict(fixture, winePrefix='relative/pfx'),
                    dict(fixture, winePrefix='/pfx\n#define UNSAFE 1'),
                    dict(fixture, gameImage='Z:\\Games\\launcher.exe'),
                    dict(fixture, gameImage='AzurPromiliaJP.exe')]:
        assert generate(invalid).returncode != 0, invalid
print('Local scope configuration rejects invalid IDs, paths, launchers and control characters')
