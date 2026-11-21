import json, os, signal, subprocess, sys, tempfile, time
from pathlib import Path
out=Path(__file__).resolve().parent
base=Path(tempfile.mkdtemp(prefix='t65-'));runtime=base/'r';runtime.mkdir(mode=0o700)
config=base/'hyprland.lua'
config.write_text('hl.monitor({ output = "", mode = "1280x800@60", position = "auto", scale = 1 })\nhl.config({ animations = { enabled = false }, ecosystem = { enforce_permissions = false } })\n')
env=dict(os.environ)
parent_display=env.get('WAYLAND_DISPLAY','wayland-1')
if not parent_display.startswith('/'):
    parent_display=str(Path(env.get('XDG_RUNTIME_DIR',f'/run/user/{os.getuid()}'))/parent_display)
for suffix in ['.config','.local/state','.local/share','.cache']:
    (base/'home'/suffix).mkdir(parents=True,exist_ok=True)
for key in ['WAYLAND_DISPLAY','HYPRLAND_INSTANCE_SIGNATURE','DISPLAY','WAYLAND_SOCKET']:
    env.pop(key,None)
env.update(HOME=str(base/'home'),XDG_CONFIG_HOME=str(base/'home/.config'),XDG_DATA_HOME=str(base/'home/.local/share'),XDG_STATE_HOME=str(base/'home/.local/state'),XDG_CACHE_HOME=str(base/'home/.cache'),XDG_RUNTIME_DIR=str(runtime),AQ_DRM_DEVICES='/dev/null',WAYLAND_DISPLAY=parent_display)
log=open(out/'compositor.log','w')
process=subprocess.Popen(['Hyprland','--config',str(config)],env=env,stdout=log,stderr=subprocess.STDOUT)
try:
    deadline=time.time()+15
    while time.time()<deadline and process.poll() is None:
        sockets=list(runtime.glob('hypr/*/.socket.sock'))
        displays=[p for p in runtime.glob('wayland-*') if not p.name.endswith('.lock')]
        if sockets and displays:
            env['HYPRLAND_INSTANCE_SIGNATURE']=sockets[0].parent.name
            env['WAYLAND_DISPLAY']=str(displays[0])
            result=subprocess.run(['hyprctl','-j','monitors'],env=env,capture_output=True,text=True)
            if result.returncode==0:
                state={'base':str(base),'pid':process.pid,'env':{k:env[k] for k in ['HOME','XDG_CONFIG_HOME','XDG_DATA_HOME','XDG_STATE_HOME','XDG_CACHE_HOME','XDG_RUNTIME_DIR','HYPRLAND_INSTANCE_SIGNATURE','WAYLAND_DISPLAY']}}
                (out/'session.json').write_text(json.dumps(state,indent=2))
                print('READY '+json.dumps(state),flush=True)
                break
        time.sleep(.1)
    else:
        print('COMPOSITOR FAILED '+str(process.poll()),flush=True)
        print((out/'compositor.log').read_text()[-4500:],flush=True)
        raise SystemExit(1)
    for line in sys.stdin:
        if line.strip()=='quit':break
        try:
            args=json.loads(line)
            result=subprocess.run(args,env=env,capture_output=True,text=True,timeout=20)
            print(json.dumps({'exit':result.returncode,'stdout':result.stdout,'stderr':result.stderr}),flush=True)
        except Exception as error:print(json.dumps({'error':str(error)}),flush=True)
finally:
    process.terminate()
    try:process.wait(timeout=5)
    except subprocess.TimeoutExpired:process.kill();process.wait()
    log.close()
