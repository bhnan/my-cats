#!/usr/bin/env python3
"""Capture one M9 phase. Never launches, quits, clicks or moves any app.

Operator must visually check the unlocked desktop before *every* phase. An
unknown lock flag is recorded, not treated as proof of an unlocked session.
"""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parent.parent


def args_parser():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--out', required=True, type=Path)
    p.add_argument('--scenario', required=True, choices=('s1', 's2'))
    p.add_argument('--round', required=True, type=int, choices=range(1, 4))
    p.add_argument('--phase', required=True, choices=('off', 'on'))
    p.add_argument('--pid', type=int, help='exact MyCatsApp PID (on phase only)')
    p.add_argument('--supplemental-5min', action='store_true',
                   help='separate 300-second on sample, in addition to paired rounds')
    p.add_argument('--visually-confirmed-unlocked', action='store_true',
                   help='operator inspected a fresh screenshot immediately before this phase')
    return p


def check_args(a):
    if not a.visually_confirmed_unlocked:
        raise ValueError('inspect a fresh screenshot first, then pass --visually-confirmed-unlocked')
    if (a.phase == 'on') != (a.pid is not None):
        raise ValueError('--pid is required only for an on phase')
    if a.supplemental_5min and a.phase != 'on':
        raise ValueError('--supplemental-5min requires an on phase')


def current_app_pids():
    r = subprocess.run(['pgrep', '-x', 'MyCatsApp'], capture_output=True, text=True)
    if r.returncode not in (0, 1):
        raise RuntimeError('cannot query MyCatsApp processes')
    return {int(v) for v in r.stdout.split()}


def verify_app(a):
    actual = current_app_pids()
    expected = {a.pid} if a.phase == 'on' else set()
    if actual != expected:
        raise RuntimeError(f'MyCatsApp PID mismatch: expected {sorted(expected)}, found {sorted(actual)}')


def invalid_status(line, scenario):
    if re.search(r'locked=true|frontID=(?:com\.apple\.loginwindow|unknown)(?:\s|$)', line):
        return 'screen locked or login/front application unknown'
    m = re.search(r'normalWindows=(-?\d+)', line)
    if not m or int(m.group(1)) < 0:
        return 'cannot inspect normal windows'
    if scenario == 's1' and int(m.group(1)) < 5:
        return 'scenario s1 needs at least five normal windows'
    return None


def main():
    parser = args_parser()
    a = parser.parse_args()
    try:
        check_args(a)
    except ValueError as e:
        parser.error(str(e))
    verify_app(a)
    a.out.mkdir(parents=True, exist_ok=True)
    stem = f'{a.scenario}-r{a.round}-{a.phase}' + ('-supplemental-5min' if a.supplemental_5min else '')
    csv = a.out / (stem + '.csv')
    watch_path = a.out / (stem + '-watch.log')
    meta_path = a.out / (stem + '.json')
    summary_path = a.out / (stem + '-measure.log')
    for path in (csv, watch_path, meta_path, summary_path):
        if path.exists():
            raise RuntimeError(f'refusing to overwrite {path}; use a fresh output directory')
    invalid = threading.Event()
    reasons = []
    latest = []
    start = dt.datetime.now(dt.timezone.utc).isoformat()
    with tempfile.TemporaryDirectory(prefix='mycats-m9-status-') as temporary:
        probe = Path(temporary) / 'session-status'
        subprocess.run(['swiftc', str(ROOT / 'Spikes/SpikeApp/session-status.swift'), '-o', str(probe)], check=True)
        verify_app(a)
        watch = subprocess.Popen([str(probe), '--watch'], stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, bufsize=1)
        measurement = None
        with watch_path.open('x', encoding='utf-8') as status_file:
            def read_status():
                for line in watch.stdout:
                    status_file.write(line); status_file.flush(); latest.append(line.strip())
                    reason = invalid_status(line, a.scenario)
                    if reason:
                        reasons.append(reason); invalid.set()
                reasons.append('session status monitor exited'); invalid.set()
            thread = threading.Thread(target=read_status, daemon=True); thread.start()
            try:
                # Starting AppKit can be slow under three-cat/toy load; do not
                # accept an absent status, but allow up to 10 seconds for it.
                for _ in range(100):
                    if invalid.wait(0.1): break
                    if latest: break
                if not latest:
                    raise RuntimeError('session status unavailable')
                if invalid.is_set():
                    raise RuntimeError(reasons[-1])
                duration = 300 if a.supplemental_5min else 50
                print(f'{stem}: warm-up 10 seconds, then {duration // 2} samples / {duration} seconds', flush=True)
                if invalid.wait(10):
                    raise RuntimeError(reasons[-1])
                verify_app(a)
                cmd = [str(ROOT / 'scripts/measure.sh'), '--duration', str(duration), '--output', str(csv)]
                if a.pid is not None: cmd.extend(['--pid', str(a.pid)])
                with summary_path.open('x', encoding='utf-8') as summary:
                    measurement = subprocess.Popen(cmd, stdout=summary, stderr=subprocess.STDOUT)
                    while measurement.poll() is None:
                        if invalid.wait(0.5):
                            raise RuntimeError(reasons[-1])
                        verify_app(a)
                    if measurement.returncode:
                        raise RuntimeError(f'measure.sh failed: {measurement.returncode}')
                verify_app(a)
                if invalid.is_set():
                    raise RuntimeError(reasons[-1])
                meta = {'scenario': a.scenario, 'round': a.round, 'phase': a.phase,
                        'pid': a.pid, 'started_utc': start,
                        'finished_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
                        'visual_confirmation': True, 'unknown_lock_flag_is_not_proof': True,
                        'other_animation': 'operator must record separately',
                        'sample_seconds': duration, 'valid': True}
                with meta_path.open('x', encoding='utf-8') as f: json.dump(meta, f, ensure_ascii=False, indent=2)
                print(f'{stem}: complete; lock unknown, if present, still requires visual verification')
            finally:
                if measurement and measurement.poll() is None:
                    measurement.terminate(); measurement.wait()
                watch.terminate(); watch.wait(); thread.join(timeout=3)
    return 0


if __name__ == '__main__':
    # Make termination run the same finally block as Ctrl-C, cleaning up only
    # the monitor and sampler owned by this invocation.
    signal.signal(signal.SIGTERM, lambda _number, _frame: (_ for _ in ()).throw(KeyboardInterrupt()))
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print('INVALID: interrupted; partial data retained', file=sys.stderr)
        sys.exit(130)
    except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
        print(f'INVALID: {exc}; retain raw files, use a fresh output directory to retry', file=sys.stderr)
        sys.exit(1)
