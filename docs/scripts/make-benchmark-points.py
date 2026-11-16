#!/usr/bin/env python3
"""Writes PNEZD files of survey-like points (a jittered 12 ft grid on rolling ground, with field codes)
for the drawing-speed benchmark: p2000.txt, p5000.txt and p20000.txt in the folder given.

    python3 docs/scripts/make-benchmark-points.py /tmp/bench
    civilstudio import /tmp/bench/p5000.txt --surface EG -o /tmp/bench/p5000.civil --imperial
"""
import math, random, sys

random.seed(7)
codes = ['GND'] * 60 + ['EP'] * 10 + ['TC'] * 8 + ['TREE 12 OAK'] * 5 + ['FH'] + ['MH'] * 2 + ['BC'] * 6 + ['FL'] * 8
folder = sys.argv[1] if len(sys.argv) > 1 else '.'
for n in (2000, 5000, 20000):
    side = int(math.sqrt(n)) + 1
    with open(f'{folder}/p{n}.txt', 'w') as f:
        k = 1
        for i in range(side):
            for j in range(side):
                if k > n:
                    break
                x = 5000 + i * 12 + random.uniform(-4, 4)
                y = 5000 + j * 12 + random.uniform(-4, 4)
                z = 100 + 8 * math.sin(x / 90) + 6 * math.cos(y / 70) + random.uniform(-.2, .2)
                f.write(f'{k},{y:.3f},{x:.3f},{z:.3f},{random.choice(codes)}\n')
                k += 1
