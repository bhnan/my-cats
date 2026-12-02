#!/bin/bash
# Sample deltas of cumulative CPU time, not top's inaccurate first sample.
set -euo pipefail
exec python3 - "$@" <<'PY'
import argparse, csv, datetime, os, statistics, subprocess, sys, time
p = argparse.ArgumentParser(description='Sample CPU-time deltas and RSS every two seconds')
p.add_argument('--pid', type=int, help='spike PID; omit for WindowServer-only baseline')
p.add_argument('--output', required=True, help='output CSV')
p.add_argument('--duration', type=int, default=300)
p.add_argument('--interval', type=int, default=2)
a = p.parse_args()
if a.duration <= 0 or a.interval <= 0 or a.duration % a.interval:
    p.error('duration must be a positive multiple of interval')
ws = [int(x) for x in subprocess.check_output(['pgrep', '-x', 'WindowServer'], text=True).split()]
if len(ws) != 1:
    sys.exit('Expected exactly one WindowServer process')
window_pid = ws[0]
ids = [window_pid] + ([a.pid] if a.pid else [])
def snap():
    result = subprocess.check_output(['ps','-o','pid=','-o','time=','-o','rss=','-p',','.join(map(str, ids))], text=True)
    data = {}
    for line in result.splitlines():
        fields = line.split()
        if len(fields) != 3: continue
        pid, clock, rss = fields
        seconds = 0
        for part in clock.split(':'): seconds = seconds * 60 + float(part)
        data[int(pid)] = (seconds, int(rss) / 1024)
    if any(i not in data for i in ids): raise RuntimeError('Sampled process disappeared')
    return data
start = time.monotonic()
previous = snap(); previous_at = time.monotonic()
rows=[]
with open(a.output,'w',newline='') as handle:
    writer=csv.writer(handle)
    writer.writerow(['timestamp_utc','elapsed_seconds','interval_seconds','process_cpu_percent','process_rss_mib','windowserver_cpu_percent'])
    for step in range(1,a.duration//a.interval+1):
        target = start + step * a.interval
        time.sleep(max(0,target-time.monotonic()))
        current=snap(); now=time.monotonic(); delta=now-previous_at
        wcpu=max(0,(current[window_pid][0]-previous[window_pid][0])*100/delta)
        cpu=max(0,(current[a.pid][0]-previous[a.pid][0])*100/delta) if a.pid else None
        rss=current[a.pid][1] if a.pid else None
        row=[datetime.datetime.now(datetime.timezone.utc).isoformat(), f'{now-start:.3f}',f'{delta:.3f}',f'{cpu:.2f}' if cpu is not None else '',f'{rss:.2f}' if rss is not None else '',f'{wcpu:.2f}']
        writer.writerow(row); handle.flush(); rows.append((cpu,rss,wcpu)); previous=current; previous_at=now
for index,label in [(0,'process_cpu_percent'),(1,'process_rss_mib'),(2,'windowserver_cpu_percent')]:
    values=[row[index] for row in rows if row[index] is not None]
    if values: print(f'{label}: mean={statistics.mean(values):.2f}, max={max(values):.2f}')
print(f'samples={len(rows)}, elapsed={time.monotonic()-start:.2f}s, output={a.output}')
PY
