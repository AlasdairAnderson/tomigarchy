import os,sys,json,time,tempfile,subprocess,shutil,signal,hashlib
from pathlib import Path
from datetime import datetime,timezone
repo=Path(sys.argv[1]).resolve(); evidence=Path(sys.argv[2]).resolve(); evidence.mkdir(parents=True,exist_ok=True)
fixture=Path(tempfile.mkdtemp(prefix='tg55-live-')); node=shutil.which('node'); daemon=None; daemon_file=None
steps=[]; secret='sk-ant-live-secret-987654321'
source_files=sorted(p for p in (repo/'companion').rglob('*.ts') if 'node_modules' not in p.parts)
def identity(): return {str(p.relative_to(repo)):hashlib.sha256(p.read_bytes()).hexdigest() for p in source_files}
before=identity(); (evidence/'implementation-before.json').write_text(json.dumps(before,indent=2))
env=os.environ.copy()
for key in ('HOME','XDG_CONFIG_HOME','XDG_STATE_HOME','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_RUNTIME_DIR'):
 env[key]=str(fixture/key.lower()); Path(env[key]).mkdir(parents=True)
env.update(PATH=str(fixture/'empty-path'),TOMIGARCHY_NO_BROWSER='1',NODE_ENV='test'); Path(env['PATH']).mkdir()
workspace=fixture/'workspace'; workspace.mkdir(); homes={x:fixture/x for x in ('work-home','personal-home')}
for p in homes.values(): p.mkdir()
probe=fixture/'provider-probes.jsonl'
source=(repo/'companion/test/t3-engine-integration.test.ts').read_text(); start=source.index('    const mockCodexScript = `',source.index('  it("mutates multiple provider instances')); start+=len('    const mockCodexScript = `'); end=source.index('\n`;',start)
fake=source[start:end].replace('${process.execPath}',node).replace('${JSON.stringify(probeLog)}',json.dumps(str(probe))).replace('\\\\','\\')
binary=fixture/'fake-codex'; binary.write_text(fake); binary.chmod(0o755)
snapshot=Path(env['XDG_STATE_HOME'])/'tomigarchy/snapshot.json'
socket=Path(env['XDG_RUNTIME_DIR'])/'tomigarchy/companion.sock'
def record(name,detail):
 steps.append({'name':name,'status':'PASS','observed':detail}); print('PASS:',name,flush=True)
 (evidence/'steps.json').write_text(json.dumps(steps,indent=2))
def snap(): return json.loads(snapshot.read_text())
def wait(check,label,timeout=35):
 deadline=time.monotonic()+timeout
 while time.monotonic()<deadline:
  try:
   value=check()
   if value: return value
  except (OSError,ValueError,KeyError): pass
  if daemon and daemon.poll() is not None: raise RuntimeError('daemon exited: '+str(daemon.returncode))
  time.sleep(.15)
 raise TimeoutError(label)
def cli(*args,ok=True):
 r=subprocess.run([node,str(repo/'bin/tomigarchy'),'companion',*args],env=env,cwd=repo,capture_output=True,text=True,timeout=20)
 response=json.loads(r.stdout) if r.stdout.strip() else {'stderr':r.stderr}
 safe_args=[a.split('=',2)[0]+'='+a.split('=',2)[1]+'=[REDACTED]' if a.startswith('--env=') else a for a in args]
 with (evidence/'cli-transcript.jsonl').open('a') as f: f.write(json.dumps({'argv':safe_args,'exitCode':r.returncode,'response':response})+'\n')
 if ok: assert r.returncode==0 and response.get('ok') is True,(safe_args,response,r.stderr)
 return response
boot_count=0
def boot():
 global daemon,daemon_file,boot_count
 boot_count+=1; daemon_file=(evidence/f'daemon-{boot_count}.log').open('w')
 daemon=subprocess.Popen([node,str(repo/'bin/tomigarchy'),'companion','serve'],env=env,cwd=workspace,stdout=daemon_file,stderr=subprocess.STDOUT,start_new_session=True)
 wait(lambda: socket.exists() and snap()['engine']['connected'],'engine/socket ready')
def stop():
 global daemon,daemon_file
 if daemon:
  daemon.send_signal(signal.SIGTERM)
  try: daemon.wait(timeout=15)
  except subprocess.TimeoutExpired:
   os.killpg(daemon.pid,signal.SIGTERM); daemon.wait(timeout=5)
  daemon=None
 if daemon_file: daemon_file.close(); daemon_file=None
try:
 boot(); record('Live daemon and engine start',{'socketMode':oct(socket.stat().st_mode & 0o777),'engineMode':snap()['engine']['mode']})
 for inst,home in [('codex-work',homes['work-home']),('codex-personal',homes['personal-home'])]:
  args=['provider','create',inst,'--provider=codex','--label='+inst,'--binary='+str(binary),'--home='+str(home),'--setup=existing']
  if inst=='codex-work': args+=['--env=WORK_ACCOUNT_TOKEN='+secret]
  cli(*args)
 cli('provider','create','claude-work','--provider=claudeAgent','--label=Claude Work','--env=ANTHROPIC_API_KEY='+secret)
 wait(lambda: all(any(p['instanceId']==i and p['status']=='ready' for p in snap()['engine']['providers']) for i in ['codex-work','codex-personal']),'Codex profiles healthy')
 record('Create multiple isolated profiles',[(p['instanceId'],p['providerId'],p['status']) for p in snap()['engine']['providers']])
 duplicate=cli('provider','create','codex-work','--provider=codex',ok=False); assert duplicate['ok'] is False
 record('Duplicate create is rejected',{'ok':duplicate['ok']})
 settings=Path(env['XDG_CONFIG_HOME'])/'tomigarchy/settings.json'; original=json.loads(settings.read_text())['providerInstances']['codex-work']
 probe.write_text('')
 cli('provider','upsert','codex-work','--provider=codex','--label=Work Renamed')
 renamed=json.loads(settings.read_text())['providerInstances']['codex-work']; assert renamed=={**original,'displayName':'Work Renamed'}
 cli('auth','setup','cli','--provider=codex','--instance=codex-work')
 configured=json.loads(settings.read_text())['providerInstances']['codex-work']; assert configured=={**original,'displayName':'Work Renamed','enabled':True}
 wait(lambda:any(p.get('hasWorkCredential') and p.get('home')==str(homes['work-home']) for p in [json.loads(l) for l in probe.read_text().splitlines()]),'preserved provider credential and home')
 record('Metadata update and auth configuration preserve credentials/home',{'label':configured['displayName'],'credentialReachedProvider':True,'homeRetained':True})
 cli('provider','default','codex-work'); assert cli('provider','default')['settings']['defaultProviderInstanceId']=='codex-work'
 stop(); assert not socket.exists(); boot()
 assert cli('provider','default')['settings']['defaultProviderInstanceId']=='codex-work'
 wait(lambda:any(p['instanceId']=='codex-work' and p['status']=='ready' for p in snap()['engine']['providers']),'restarted Work ready')
 record('Preferred default persists across daemon/engine restart',{'default':'codex-work'})
 for name,opts,expected in [('Default Work',[],'codex-work'),('Explicit Personal',['--provider=codex','--instance=codex-personal'],'codex-personal')]:
  response=cli('start','--workspace='+str(workspace),'--title='+name,*opts); key=response['result']['subjectKey']; assert key['providerInstanceId']==expected
  wait(lambda:any(s['key']['nativeId']==key['nativeId'] and s['key']['providerId']=='codex' and s['key']['providerInstanceId']==expected for s in snap()['subjects']),'snapshot reflects created profile binding')
  record(name+' thread creation',key)
 cli('provider','upsert','codex-work','--provider=codex','--disabled')
 wait(lambda:any(p['instanceId']=='codex-work' and p['status']=='unconfigured' for p in snap()['engine']['providers']),'disabled Work status')
 fallback=cli('start','--workspace='+str(workspace),'--title=Healthy fallback')['result']['subjectKey']; assert fallback['providerInstanceId']=='codex-personal'
 record('Unhealthy preferred default falls back to healthy profile',fallback)
 cli('provider','remove','codex-work'); assert cli('provider','default')['settings']=={}
 wait(lambda:not any(p['instanceId']=='codex-work' for p in snap()['engine']['providers']),'removed profile absent')
 record('Removing default clears preference and removes profile',{'settings':{},'workAbsent':True})
 fallback=cli('start','--workspace='+str(workspace),'--title=Removed default fallback')['result']['subjectKey']; assert fallback['providerInstanceId']=='codex-personal'
 record('Removed default falls back to remaining healthy profile',fallback)
 (evidence/'final-snapshot.json').write_text(json.dumps(snap(),indent=2))
 for path in [settings,snapshot,Path(env['XDG_CONFIG_HOME'])/'tomigarchy/companion-settings.json',Path(env['XDG_STATE_HOME'])/'tomigarchy/companion.json']:
  assert secret not in path.read_text(),str(path)
 for path in evidence.glob('daemon-*.log'): assert secret not in path.read_text()
 record('Secrets excluded from settings, snapshots, state and daemon logs',{'plaintextFound':False})
 stop(); assert not socket.exists(); record('Graceful shutdown cleans socket',{'socketAbsent':True})
 assert identity()==before; record('Implementation source unchanged',{'head':subprocess.check_output(['git','rev-parse','HEAD'],cwd=repo,text=True).strip()})
 (evidence/'result.json').write_text(json.dumps({'verdict':'VERIFIED','scope':'working tree, uncommitted','generatedAt':datetime.now(timezone.utc).isoformat(),'steps':len(steps),'fixtureProvider':'local fake codex; real CLI/daemon/T3 engine/RPC/persistence'},indent=2))
except BaseException as e:
 (evidence/'failure.json').write_text(json.dumps({'type':type(e).__name__,'message':str(e),'stepsPassed':len(steps)},indent=2)); raise
finally:
 stop(); shutil.rmtree(fixture)
