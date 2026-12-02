#!/usr/bin/env python3
"""Summarize three existing M9 off/on CSV pairs; never controls the desktop."""
import argparse
import csv
import datetime as dt
import json
import math
from pathlib import Path
import statistics
import sys


def load_phase(directory, scenario, number, phase):
    stem = f'{scenario}-r{number}-{phase}'
    meta = json.loads((directory / f'{stem}.json').read_text(encoding='utf-8'))
    if (meta.get('scenario'), meta.get('round'), meta.get('phase'), meta.get('valid')) != (scenario, number, phase, True):
        raise ValueError(f'{stem}: missing or invalid phase metadata')
    with (directory / f'{stem}.csv').open(newline='', encoding='utf-8') as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 25:
        raise ValueError(f'{stem}: expected 25 samples, got {len(rows)}')
    parsed = []
    for r in rows:
        try:
            interval = float(r['interval_seconds'])
            ws = float(r['windowserver_cpu_percent'])
            cpu = float(r['process_cpu_percent']) if r['process_cpu_percent'] else None
            rss = float(r['process_rss_mib']) if r['process_rss_mib'] else None
        except (KeyError, ValueError) as exc:
            raise ValueError(f'{stem}: invalid sample') from exc
        nums = [interval, ws] + ([cpu, rss] if phase == 'on' else [])
        if any(v is None or not math.isfinite(v) or v < 0 for v in nums) or interval <= 0:
            raise ValueError(f'{stem}: nonfinite, negative or missing sample')
        if phase == 'off' and (cpu is not None or rss is not None):
            raise ValueError(f'{stem}: off phase unexpectedly has app metrics')
        parsed.append((interval, ws, cpu, rss))
    seconds = sum(r[0] for r in parsed)
    if not 49 <= seconds <= 65:
        raise ValueError(f'{stem}: unexpected measured duration {seconds:.2f} seconds')
    begin = dt.datetime.fromisoformat(meta['started_utc'])
    end = dt.datetime.fromisoformat(meta['finished_utc'])
    if begin.tzinfo is None or end.tzinfo is None or end <= begin:
        raise ValueError(f'{stem}: invalid phase timestamps')
    def mean(column): return sum(r[column] * r[0] for r in parsed) / seconds
    return {'start': begin, 'end': end, 'seconds': seconds, 'ws': mean(1),
            'cpu': mean(2) if phase == 'on' else None,
            'rss': mean(3) if phase == 'on' else None,
            'max_rss': max(r[3] for r in parsed) if phase == 'on' else None}


def summarize(directory, scenario):
    pairs = []
    previous = None
    for n in range(1, 4):
        off = load_phase(directory, scenario, n, 'off')
        on = load_phase(directory, scenario, n, 'on')
        if off['end'] > on['start'] or (previous and previous > off['start']):
            raise ValueError(f'round {n}: phases are not ordered off→on')
        previous = on['end']
        pairs.append({'round': n, 'ws_off': off['ws'], 'ws_on': on['ws'],
                      'delta': on['ws'] - off['ws'], 'cpu': on['cpu'],
                      'rss': on['rss'], 'max_rss': on['max_rss'],
                      'seconds': on['seconds']})
    seconds = sum(p['seconds'] for p in pairs)
    return {'scenario': scenario, 'rounds': pairs, 'on_sample_seconds': seconds,
            'cpu_mean': sum(p['cpu'] * p['seconds'] for p in pairs)/seconds,
            'rss_mean_mib': sum(p['rss'] * p['seconds'] for p in pairs)/seconds,
            'rss_max_mib': max(p['max_rss'] for p in pairs),
            'ws_delta_mean': statistics.mean(p['delta'] for p in pairs),
            'ws_delta_min': min(p['delta'] for p in pairs),
            'ws_delta_max': max(p['delta'] for p in pairs),
            'five_minutes_sampled': seconds >= 300}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--out', required=True, type=Path)
    p.add_argument('--scenario', required=True, choices=('s1', 's2'))
    a = p.parse_args()
    try:
        result = summarize(a.out, a.scenario)
    except (OSError, ValueError, KeyError, TypeError) as e:
        p.exit(1, f'Invalid/incomplete data: {e}\n')
    for row in result['rounds']:
        print('round={round} CPU={cpu:.2f}% RSS={rss:.2f} MiB WS off={ws_off:.2f}% on={ws_on:.2f}% Δ={delta:+.2f} pp'.format(**row))
    print('mean CPU={cpu_mean:.2f}%, RSS={rss_mean_mib:.2f} MiB, max RSS={rss_max_mib:.2f} MiB, WS Δ={ws_delta_mean:+.2f} pp (range {ws_delta_min:+.2f}…{ws_delta_max:+.2f})'.format(**result))
    print(f"App-on effective samples={result['on_sample_seconds']:.1f}s; spec §11 requires 300s; the requested 3×60s pairs supply ~150s. Do not claim 5-minute sampling unless separately measured.")
    print('Operator must separately document unlocked visual checks and actual scenario (3 cats and both toys moving for s2).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
