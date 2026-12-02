#!/usr/bin/env python3
"""One 60s off/on pair; call only after visually confirming unlocked desktop.

The probe watches lock/login/window count throughout, including warm-up and
sampling. The helper owns and cleans up only its own app and monitor processes.
"""
import csv, os, pathlib, re, statistics, subprocess, sys, threading, time

if len(sys.argv) != 4 or sys.argv[1] != '--visually-confirmed-unlocked':
    raise SystemExit('usage: paired-m3.py --visually-confirmed-unlocked OUTPUT_DIR ROUND')
root=pathlib.Path(__file__).resolve().parent.parent
out=pathlib.Path(sys.argv[2]);round_id=int(sys.argv[3]);out.mkdir(parents=True,exist_ok=True)
if round_id not in (1,2,3): raise SystemExit('round must be 1, 2, or 3')
if subprocess.run(['pgrep','-x','MyCatsApp'],stdout=subprocess.DEVNULL).returncode==0:
    raise SystemExit('MyCatsApp already running; refusing to measure')
probe=pathlib.Path('/tmp/mycats-m3-session-status')
if not probe.exists(): subprocess.run(['swiftc',str(root/'Spikes/SpikeApp/session-status.swift'),'-o',str(probe)],check=True)
pre=subprocess.run([str(probe),'--visually-confirmed-unlocked'],capture_output=True,text=True)
if pre.returncode: raise SystemExit('preflight failed: '+pre.stdout+pre.stderr)
print('round',round_id,'preflight:',pre.stdout.strip(),flush=True)
prefix=out/f'round-{round_id}'
watch_file=open(str(prefix)+'-watch.log','w',buffering=1)
phase_file=open(str(prefix)+'-phases.log','w',buffering=1)
invalid=threading.Event();latest=['unavailable']
watch=subprocess.Popen([str(probe),'--watch'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,bufsize=1)
app=None;measurement=None

def reader():
    for line in watch.stdout:
        watch_file.write(line);latest[0]=line.strip()
        if re.search(r'locked=true|frontID=(?:com\.apple\.loginwindow|unknown)|normalWindows=(?:-1|[0-4])(?:\D|$)',line):
            invalid.set()
thread=threading.Thread(target=reader,daemon=True);thread.start()

def wait_safe(seconds):
    if invalid.wait(seconds): raise RuntimeError('lock/login/insufficient-windows detected; pair invalid')

def phase(name,pid=None):
    global measurement
    line=f'{name} start {time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime())} {latest[0]}'
    print(line,flush=True);phase_file.write(line+'\n');wait_safe(10)
    args=[str(root/'scripts/measure.sh'),'--duration','50','--output',str(prefix)+f'-{name}.csv']
    if pid is not None: args += ['--pid',str(pid)]
    with open(str(prefix)+f'-{name}-summary.txt','w') as summary:
        measurement=subprocess.Popen(args,stdout=summary,stderr=subprocess.STDOUT)
        while measurement.poll() is None:
            if invalid.wait(0.5):
                measurement.terminate();measurement.wait();raise RuntimeError('lock/login/insufficient-windows detected; pair invalid')
        if measurement.returncode: raise RuntimeError(f'measure failed: {measurement.returncode}')
        measurement=None
    if invalid.is_set(): raise RuntimeError('lock/login/insufficient-windows detected; pair invalid')

try:
    wait_safe(1)
    phase('off')
    app_log=open(str(prefix)+'-app.log','w')
    app=subprocess.Popen([str(root/'build/我家的猫.app/Contents/MacOS/MyCatsApp'),'--demo','--duration','75'],stdout=app_log,stderr=subprocess.STDOUT)
    wait_safe(1)
    if app.poll() is not None: raise RuntimeError('app exited before measurement')
    phase('on',app.pid)
    app.terminate();app.wait(timeout=10);app=None;app_log.close()
    if invalid.is_set(): raise RuntimeError('lock/login/insufficient-windows detected; pair invalid')
    def vals(name,col):
        with open(str(prefix)+f'-{name}.csv',newline='') as f: return [float(row[col]) for row in csv.DictReader(f) if row[col]]
    off=statistics.mean(vals('off','windowserver_cpu_percent'));on=statistics.mean(vals('on','windowserver_cpu_percent'))
    cpu=statistics.mean(vals('on','process_cpu_percent'));rss=statistics.mean(vals('on','process_rss_mib'))
    result=f'round={round_id} process_cpu={cpu:.2f}% rss={rss:.2f}MiB ws_off={off:.2f}% ws_on={on:.2f}% delta={on-off:+.2f}pp'
    print(result,flush=True);(out/f'round-{round_id}.result').write_text(result+'\n')
finally:
    if measurement and measurement.poll() is None: measurement.terminate();measurement.wait()
    if app and app.poll() is None: app.terminate();app.wait()
    watch.terminate();watch.wait();thread.join(timeout=2);watch_file.close();phase_file.close()
