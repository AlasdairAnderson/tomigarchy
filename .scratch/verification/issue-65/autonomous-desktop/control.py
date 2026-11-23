import json,os,subprocess,sys,time
from pathlib import Path
out=Path(__file__).resolve().parent
nested=json.loads((out/'session.json').read_text())
fixture=json.loads((out/'fixture-session.json').read_text())
env={**os.environ,**nested['env']}
def state():
    childenv={**env,**fixture['env']}
    result=subprocess.run(['quickshell','ipc','-p',fixture['config'],'call','issue65.verify','state'],env=childenv,capture_output=True,text=True,check=True)
    return json.loads(result.stdout.strip())
action=sys.argv[1]
if action=='state': result=state()
elif action=='click':
    before=state();target=before['targets'][sys.argv[2]]
    subprocess.run([str(out/'pointer'),str(round(target['x'])),str(round(target['y'])),'click'],env=env,check=True)
    time.sleep(.25);result=state();result={'clicked':sys.argv[2],'point':target,'after':result}
elif action=='point':
    subprocess.run([str(out/'pointer'),sys.argv[2],sys.argv[3],'click'],env=env,check=True);time.sleep(.25);result=state()
elif action=='type':
    subprocess.run(['wtype','-M','ctrl','-k','a','-m','ctrl','-d','20',sys.argv[2],'-k','Return'],env=env,check=True)
    time.sleep(.3);result=state()
elif action=='shot':
    path=out/(sys.argv[2]+'.png')
    subprocess.run(['grim','-o',sys.argv[3] if len(sys.argv)>3 else 'WAYLAND-1',str(path)],env=env,check=True,timeout=8);result={'screenshot':str(path)}
elif action=='quit':
    subprocess.run(['quickshell','ipc','-p',fixture['config'],'call','issue65.verify','quitFixture'],env={**env,**fixture['env']},check=True);result={'quit':True}
else:raise SystemExit('Unknown action')
with (out/'native-actions.jsonl').open('a') as log:log.write(json.dumps({'time':time.time(),'action':sys.argv[1:],'result':result})+'\n')
print(json.dumps(result))
