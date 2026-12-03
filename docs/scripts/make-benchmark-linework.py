#!/usr/bin/env python3
"""Writes a DXF that is heavy the way an imported site plan is: a few loose objects in model space and
nearly all of the linework inside blocks, inserted many times, turned and scaled, some of them nested.
For the drawing-speed benchmark of lines (the points one is make-benchmark-points.py).

    python3 docs/scripts/make-benchmark-linework.py /tmp/bench/linework.dxf [inserts]
    civilstudio import-dxf /tmp/bench/linework.dxf -o /tmp/bench/linework.civil

With the default 400 inserts the drawing has about half a million line and arc segments.
"""
import math, random, sys

random.seed(11)
path = sys.argv[1] if len(sys.argv) > 1 else 'linework.dxf'
inserts = int(sys.argv[2]) if len(sys.argv) > 2 else 400
out = []


def g(*pairs):
    for code, value in zip(pairs[::2], pairs[1::2]):
        out.append(f'{code}\n{value}')


layers = [('C-ROAD', 1, 'CONTINUOUS'), ('C-CURB', 2, 'CONTINUOUS'), ('C-BLDG', 3, 'CONTINUOUS'), ('C-UTIL', 4, 'DASHED'),
          ('C-TOPO', 8, 'CONTINUOUS'), ('C-PROP', 6, 'CENTER'), ('C-ANNO', 7, 'CONTINUOUS'), ('C-LAND', 94, 'CONTINUOUS')]

g(0, 'SECTION', 2, 'TABLES')
g(0, 'TABLE', 2, 'LTYPE', 70, 3)
g(0, 'LTYPE', 2, 'CONTINUOUS', 70, 0, 3, 'Solid line', 72, 65, 73, 0, 40, 0.0)
g(0, 'LTYPE', 2, 'DASHED', 70, 0, 3, 'Dashed', 72, 65, 73, 2, 40, 0.75, 49, 0.5, 49, -0.25)
g(0, 'LTYPE', 2, 'CENTER', 70, 0, 3, 'Center', 72, 65, 73, 4, 40, 2.0, 49, 1.25, 49, -0.25, 49, 0.25, 49, -0.25)
g(0, 'ENDTAB')
g(0, 'TABLE', 2, 'LAYER', 70, len(layers))
for name, colour, linetype in layers:
    g(0, 'LAYER', 2, name, 70, 0, 62, colour, 6, linetype)
g(0, 'ENDTAB')
g(0, 'ENDSEC')


def line(layer, x1, y1, x2, y2):
    g(0, 'LINE', 8, layer, 10, f'{x1:.3f}', 20, f'{y1:.3f}', 11, f'{x2:.3f}', 21, f'{y2:.3f}')


def polyline(layer, pts, closed=False):
    g(0, 'LWPOLYLINE', 8, layer, 90, len(pts), 70, 1 if closed else 0)
    for x, y in pts:
        g(10, f'{x:.3f}', 20, f'{y:.3f}')


def detail(k):
    """One block: a 60 x 40 piece of a plan, about 1,300 segments."""
    rnd = random.Random(k)
    for _ in range(420):
        x, y = rnd.uniform(0, 60), rnd.uniform(0, 40)
        a, d = rnd.uniform(0, 2 * math.pi), rnd.uniform(.5, 6)
        line(rnd.choice(layers)[0], x, y, x + d * math.cos(a), y + d * math.sin(a))
    for _ in range(60):
        g(0, 'ARC', 8, 'C-CURB', 10, f'{rnd.uniform(0, 60):.3f}', 20, f'{rnd.uniform(0, 40):.3f}', 40, f'{rnd.uniform(.5, 4):.3f}',
          50, f'{rnd.uniform(0, 360):.2f}', 51, f'{rnd.uniform(0, 360):.2f}')
    for _ in range(30):
        g(0, 'CIRCLE', 8, 'C-LAND', 10, f'{rnd.uniform(0, 60):.3f}', 20, f'{rnd.uniform(0, 40):.3f}', 40, f'{rnd.uniform(.3, 2):.3f}')
    for _ in range(24):
        x, y = rnd.uniform(0, 60), rnd.uniform(0, 40)
        pts = []
        for _ in range(30):
            pts.append((x, y))
            x += rnd.uniform(-1.5, 2.5)
            y += rnd.uniform(-1.5, 1.5)
        polyline(rnd.choice(('C-TOPO', 'C-UTIL', 'C-PROP')), pts)
    for _ in range(6):
        g(0, 'TEXT', 8, 'C-ANNO', 10, f'{rnd.uniform(0, 55):.3f}', 20, f'{rnd.uniform(0, 38):.3f}', 40, 0.8, 1, f'DETAIL {k}')


g(0, 'SECTION', 2, 'BLOCKS')
details = 40
for k in range(details):
    g(0, 'BLOCK', 8, '0', 2, f'DETAIL{k}', 70, 0, 10, 0, 20, 0)
    detail(k)
    g(0, 'ENDBLK', 8, '0')
# Blocks of blocks, as a plan's sheets and assemblies are.
for k in range(8):
    g(0, 'BLOCK', 8, '0', 2, f'GROUP{k}', 70, 0, 10, 0, 20, 0)
    for j in range(4):
        g(0, 'INSERT', 8, '0', 2, f'DETAIL{(k * 4 + j) % details}', 10, j % 2 * 62, 20, j // 2 * 42, 41, 1, 42, 1, 50, 0)
    g(0, 'ENDBLK', 8, '0')
g(0, 'ENDSEC')

g(0, 'SECTION', 2, 'ENTITIES')
side = int(math.sqrt(inserts)) + 1
n = 0
for i in range(side):
    for j in range(side):
        if n >= inserts:
            break
        if n % 10 == 0:
            g(0, 'INSERT', 8, '0', 2, f'GROUP{n // 10 % 8}', 10, 5000 + i * 130, 20, 5000 + j * 90, 41, 1, 42, 1, 50, 0)
        else:
            s = random.choice((1, 1, 1, .5, 1.5))
            g(0, 'INSERT', 8, random.choice(layers)[0], 2, f'DETAIL{n % details}', 10, 5000 + i * 130 + random.uniform(-10, 10),
              20, 5000 + j * 90 + random.uniform(-10, 10), 41, s, 42, s, 50, random.choice((0, 0, 90, 180, 37.5)))
        n += 1
for _ in range(1500):
    x, y = 5000 + random.uniform(0, side * 130), 5000 + random.uniform(0, side * 90)
    line(random.choice(layers)[0], x, y, x + random.uniform(-40, 40), y + random.uniform(-40, 40))
for k in range(60):
    g(0, 'TEXT', 8, 'C-ANNO', 10, 5000 + random.uniform(0, side * 130), 20, 5000 + random.uniform(0, side * 90), 40, 6, 1, f'AREA {k + 1}')
g(0, 'ENDSEC')
g(0, 'EOF')

with open(path, 'w') as f:
    f.write('\n'.join(str(v) if not isinstance(v, str) else v for v in out) + '\n')
print(f'{path}: {inserts} inserts of {details} blocks')
