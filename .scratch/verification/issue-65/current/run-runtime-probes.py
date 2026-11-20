from pathlib import Path
import subprocess
import sys

root=Path(__file__).resolve().parents[4]
out=Path(__file__).resolve().parent
cases=[('live-quota-probe.test.ts','verify-issue65-live-quota.test.ts','live-quota.log'),
       ('live-provider-wire.test.ts','verify-issue65-provider-wire.test.ts','provider-wire.log')]
failed=False
for source,target,log in cases:
    probe=root/'companion/test'/target
    if probe.exists(): raise SystemExit(f'Refusing to overwrite {probe}')
    try:
        probe.write_bytes((out/source).read_bytes())
        result=subprocess.run(['pnpm','--dir','vendor/t3code','--filter','@tomigarchy/companion','exec','vp','test','run',f'test/{target}'],cwd=root,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        (out/log).write_text(result.stdout)
        print(f'{source}: exit {result.returncode}')
        for line in result.stdout.splitlines():
            if any(marker in line for marker in ['LIVE_QUOTA_PROBE','REAL_ENGINE_STATUS_PROBE','FAIL ','Test Files','Tests ']): print(line)
        failed=failed or result.returncode != 0
    finally:
        probe.unlink(missing_ok=True)
sys.exit(1 if failed else 0)
