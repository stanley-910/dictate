# python3 menubar.py : prints BirdDots' coarse and fine dot lists (Sources/hum/BirdDots.swift) from art.bmp.
# The coarse grid is finegrid at scale 1, one dot a cell, dots under r 0.14 dropped. The beak is left out of the
# grid and laid along its own line instead, so it never steps down a row: the first dot the size and spacing of
# the face's, each next one smaller and closer, coarse to fine to the tip.
import math
import finegrid

def coarse():
    d, p = finegrid.grid(1, digits=None); out = []
    for j, row in enumerate(d):
        for i, v in enumerate(row):
            r = round(0.58 * math.sqrt(v), 2)
            if r >= 0.14 and p[j][i] != 'k': out.append((i + .5, j + .5, r))
    return out

def beak(a=(27.25, 8.74), tip=(34.4, 10.27), s0=0.8, s1=0.28, k=0.47):
    L = math.hypot(tip[0] - a[0], tip[1] - a[1]); out = []; d = 0.0
    while d <= L:
        t = d / L; sp = s0 * (s1 / s0) ** t
        out.append((a[0] + (tip[0] - a[0]) * t, a[1] + (tip[1] - a[1]) * t, k * sp)); d += sp
    return out

def swift(ds, dec):
    items = [f'({x:.2f}, {y:.2f}, {r:.{dec}f})' for x, y, r in ds]
    return '\n'.join('        ' + ', '.join(items[i:i + 6]) + ',' for i in range(0, len(items), 6))

if __name__ == '__main__':
    print('    static let coarse: [(CGFloat, CGFloat, CGFloat)] = [\n' + swift(coarse(), 2) + '\n    ]')
    print('    static let fine: [(CGFloat, CGFloat, CGFloat)] = [\n' + swift(beak(), 3) + '\n    ]')
