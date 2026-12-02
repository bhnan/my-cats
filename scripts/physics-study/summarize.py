#!/usr/bin/env python3
"""Summarize measured trajectories; retain all raw CSVs and contact logs."""
import csv
import math
import pathlib
import sys

root = pathlib.Path(sys.argv[1])

def read(name):
    with (root / f'{name}.csv').open() as f:
        return [{k: float(v) for k, v in row.items()} for row in csv.DictReader(f)]

def amplitude(rows):
    x = [r['rendered_center_x'] for r in rows]
    return (max(x) - min(x)) / 2

def tail_speed(rows, start):
    return max(r['center_speed'] for r in rows if r['t'] >= start)

def envelope(rows, start):
    last = rows[-1]
    samples = [math.hypot(r['rendered_center_x'] - last['rendered_center_x'], r['rendered_center_y'] - last['rendered_center_y']) for r in rows if r['t'] >= start]
    peaks = [samples[i] for i in range(1, len(samples)-1) if samples[i] > samples[i-1] and samples[i] >= samples[i+1] and samples[i] > 0.05]
    return peaks

def check(name, ok, text):
    print(f'{name}: {"PASS" if ok else "FAIL"} {text}')
    return bool(ok)

still, slow, medium, fast, stop, paw = [read(x) for x in ['still','slow','medium','fast','fast_stop','paw_contact']]
above = lambda r: max(x['rendered_center_y'] - x['actual_anchor_y'] for x in r)
rest = tail_speed(still, 1)
stop_speed = tail_speed(stop, 3.5)
peaks = envelope(stop, 3.5)
before = min(paw, key=lambda r: abs(r['t'] - 5.0))
paw_distance = max(math.hypot(r['rendered_center_x'] - before['rendered_center_x'], r['rendered_center_y'] - before['rendered_center_y']) for r in paw if r['t'] >= 5)
paw_speed = tail_speed(paw, 7)
contact = (root / 'paw-contact.log').read_text().strip()
results = [
    check('still', rest < 5, f'tail {rest:.2f} pt/s < 5'),
    check('slow', 42.5 <= amplitude(slow) <= 65, f'amplitude {amplitude(slow):.2f} pt in [42.5,65]'),
    check('medium', 240 <= amplitude(medium) <= 450 and above(medium) <= 28.8, f'amplitude {amplitude(medium):.2f} pt in [240,450]; peak over anchor {above(medium):.2f} <= 28.8'),
    check('fast', amplitude(fast) <= 180 and above(fast) <= 28.8, f'amplitude {amplitude(fast):.2f} <= 180; peak over anchor {above(fast):.2f} <= 28.8'),
    check('fast_stop', stop_speed < 20 and all(y <= x + .05 for x,y in zip(peaks,peaks[1:])), f'tail {stop_speed:.2f} pt/s < 20; peak envelope {[round(x,2) for x in peaks]}'),
    check('paw_contact', bool(contact) and 'sweep' in contact and 43.2 <= paw_distance <= 144 and paw_speed < 20, f'displacement {paw_distance:.2f} pt in [43.2,144]; tail {paw_speed:.2f} pt/s < 20; {contact}'),
]
for deg in range(0, 360, 45):
    rows = read(f'ball_{deg}')
    last = rows[-1]
    dx, dy = last['ground_x'] - 800, last['ground_y'] - 500
    theta = math.radians(deg)
    forward = dx * math.cos(theta) + dy * math.sin(theta)
    inside = all(19 <= r['ground_x'] <= 1581 and 19 <= r['ground_y'] <= 981 for r in rows)
    speed = math.hypot(last['vx'], last['vy'])
    results.append(check(f'ball_{deg}', forward > 0 and inside and speed < 5,
                         f'forward={forward:.1f} pt inside={inside} final speed={speed:.2f} pt/s'))
sys.exit(0 if all(results) else 1)
