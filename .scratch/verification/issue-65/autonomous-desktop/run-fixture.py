"""Launch the current candidate in isolated XDG state; no installation or live commands."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

here = Path(__file__).resolve().parent
repo = here.parents[3]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--load-smoke', action='store_true', help='Close automatically; proves loading only, never manual acceptance')
args = parser.parse_args()
patch = subprocess.check_output(['git', '-c', 'diff.mnemonicPrefix=true', '-c', 'diff.algorithm=histogram', 'diff', '--binary', '452e77861513434197c0d8592217a3bb874e83b5'], cwd=repo)
for name in ['plugin/CompanionTextInput.qml', 'companion/test/provider-admin-runtime.test.ts', 'companion/test/auth-cli.test.ts', 'companion/test/quota-projection-runtime.test.ts']:
    patch += subprocess.run(['git', '-c', 'diff.mnemonicPrefix=true', '-c', 'diff.algorithm=histogram', 'diff', '--no-index', '--binary', '--', '/dev/null', name], cwd=repo, stdout=subprocess.PIPE).stdout
expected = '7c018858864ecd458db523e88f5290654218ef8d1614913d93d0aa7bee388022'
actual = hashlib.sha256(patch).hexdigest()
if actual != expected:
    raise SystemExit('Candidate changed; refresh the acceptance handoff before running this fixture.')
with tempfile.TemporaryDirectory(prefix='tg-manual-65-') as tmp:
    base = Path(tmp)
    config = base / 'qml'
    shutil.copytree(repo / 'plugin', config)
    omarchy = Path(os.environ.get('OMARCHY_PATH', '/usr/share/omarchy'))
    for module in ['Commons', 'Ui']:
        (config / module).symlink_to(omarchy / 'shell' / module, target_is_directory=True)
    shutil.copyfile(here / 'manual-shell.qml', config / 'shell.qml')
    script = (repo / 'tests/test_omarchy_plugin.sh').read_text()
    match = re.search(r"<<'SNAPSHOT'\n(.*?)\nSNAPSHOT", script, re.S)
    if not match:
        raise SystemExit('Repository snapshot fixture not found')
    snapshot = json.loads(match.group(1))
    snapshot['generatedAt'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    snapshot['engine']['providers'] = [{
        'instanceId': 'codex', 'providerId': 'codex', 'label': 'Verification fixture',
        'setupMode': 'existing', 'status': 'ready', 'authMethod': 'cli',
    }]
    home = base / 'home'
    state = home / '.local/state/tomigarchy'
    state.mkdir(parents=True)
    (state / 'snapshot.json').write_text(json.dumps(snapshot))
    runtime = base / 'runtime'
    runtime.mkdir(mode=0o700)
    env = dict(os.environ)
    display = env.get('WAYLAND_DISPLAY', 'wayland-1')
    if not display.startswith('/'):
        display = str(Path(env.get('XDG_RUNTIME_DIR', f'/run/user/{os.getuid()}')) / display)
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
               XDG_STATE_HOME=str(home / '.local/state'), XDG_DATA_HOME=str(home / '.local/share'),
               XDG_CACHE_HOME=str(home / '.cache'), XDG_RUNTIME_DIR=str(runtime),
               WAYLAND_DISPLAY=display, QT_QPA_PLATFORM='wayland', QT_QPA_PLATFORMTHEME='none',
               TOMIGARCHY_DISABLE_AUDIO='1', VERIFY_AUTO_CLOSE='1' if args.load_smoke else '0')
    mode = 'load-smoke' if args.load_smoke else 'manual'
    print(f'Candidate {actual}; {mode} fixture. Close with Quit fixture or Ctrl-C.', flush=True)
    print('Settings and commands are captured before cleanup; no live daemon is used.', flush=True)
    (here / 'fixture-session.json').write_text(json.dumps({'config': str(config), 'env': {k: env[k] for k in ['HOME','XDG_CONFIG_HOME','XDG_STATE_HOME','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_RUNTIME_DIR','WAYLAND_DISPLAY']}, 'settings': str(home / '.config/tomigarchy/settings.json')}, indent=2))
    result = subprocess.run(['quickshell', '-p', str(config), '--no-color'], env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    (here / f'{mode}.log').write_text(result.stdout)
    settings = home / '.config/tomigarchy/settings.json'
    record = {'candidate_sha256': actual, 'mode': mode, 'acceptance_status': 'NOT ASSESSED',
              'time_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'quickshell_exit': result.returncode,
              'settings': json.loads(settings.read_text()) if settings.exists() else None}
    (here / f'{mode}-session.json').write_text(json.dumps(record, indent=2) + '\n')
    print(result.stdout)
    if 'MANUAL FIXTURE READY' not in result.stdout:
        raise SystemExit('Fixture failed to load; inspect the log')
    if not args.load_smoke:
        print('Human observations still need to be recorded; this launcher does not mark acceptance PASS.')
