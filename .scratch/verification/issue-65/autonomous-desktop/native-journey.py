import json,os,subprocess,time
from pathlib import Path
out=Path(__file__).resolve().parent

def ctl(*args):
    r=subprocess.run(['python3',str(out/'control.py'),*args],capture_output=True,text=True,check=True)
    value=json.loads(r.stdout)
    return value.get('after',value)
def click(name):return ctl('click',name)
def state():return ctl('state')
def shot(name,screen='VERIFY-2'):return ctl('shot',name,screen)
def passed(name,value):
    print('NATIVE PASS '+name+' '+json.dumps({k:value.get(k) for k in ['tab','detached','subject','sound','terminal','petScreen','drawer','alert','conversation']}),flush=True)

s=click('tabMouseArea_avatars');assert s['tab']=='avatars';shot('native-avatars');passed('avatars pointer navigation',s)
s=click('tabMouseArea_settings');assert s['tab']=='settings'
click('toolOverrideInput_terminalCommand');s=ctl('type','native-final-check');assert s['terminal']=='native-final-check'
if s['sound']:s=click('soundToggleMouseArea');assert not s['sound']
s=click('soundToggleMouseArea');assert s['sound'];shot('native-settings')
click('fixtureReload');time.sleep(.4);s=click('tabMouseArea_settings')
assert s['terminal']=='native-final-check' and s['sound'];passed('native typing and settings reload',s)
f=json.loads((out/'fixture-session.json').read_text());saved=json.loads(Path(f['settings']).read_text())
assert saved['terminalCommand']=='native-final-check' and saved['soundEnabled'] is True
(out/'native-settings-readback.json').write_text(json.dumps(saved,indent=2))
s=click('tabMouseArea_chats');assert s['tab']=='chats'
s=click('chatCardOpenMouseArea');assert s['conversation'] and s['subject'];shot('native-conversation')
s=click('backToChatsMouseArea');assert not s['conversation'] and not s['subject'];passed('docked chat and back',s)
s=click('newChatMouseArea');assert s['drawer'];shot('native-new-chat')
s=click('newChatMouseArea');assert not s['drawer'];passed('new chat drawer',s)
s=click('surfaceToggleButton');assert s['detached'] and 'tabMouseArea_settings' not in s['targets'];shot('native-detached')
old=s['petScreen'];s=click('detachedScreenSwitchButton');assert s['petScreen']!=old;shot('native-second-output',s['petScreen']);passed('native two-display switch',s)
nested=json.loads((out/'session.json').read_text());env={**os.environ,**nested['env']}
layers=json.loads(subprocess.check_output(['hyprctl','-j','layers'],env=env,text=True));(out/'native-layers.json').write_text(json.dumps(layers,indent=2))
assert any(layer['namespace']=='tomigarchy-pet' for items in layers[s['petScreen']]['levels'].values() for layer in items)
s=click('chatCardOpenMouseArea');assert s['conversation'];s=click('backToChatsMouseArea');assert not s['conversation'];passed('detached chat and back',s)
s=click('fixtureError');assert s['alert'];s=click('providerAlertMouseArea');assert not s['detached'] and s['tab']=='settings';passed('detached alert routes to docked settings',s)
# Alert navigation opens the real product keyboard panel above the fixture. Dismiss it natively first.
ctl('point','2000','300')
s=click('fixtureHealthy');s=click('tabMouseArea_chats');assert not s['alert']
s=click('fixtureTheme');shot('native-theme');click('fixtureTheme');passed('live token rendering after pointer action',s)
(out/'native-result.json').write_text(json.dumps({'verdict':'PASS','boundaries':'Native Wayland pointer and virtual keyboard; read-only fixture IPC; controlled provider snapshots; no live agent commands','final_state':state()},indent=2))
print('NATIVE JOURNEY PASS',flush=True)
