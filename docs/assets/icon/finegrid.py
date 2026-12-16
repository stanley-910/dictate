# finegrid.py S out.json : the menu bar bird's halftone density at S x the BirdDots screen, from the source art.
# The same mapping that made BirdDots: the bird's box (12,70)-(552,505) in art.bmp, 35 cells across;
# density v = min(1, max(0, mean darkness - 0.12) / 0.88 * 1.7); BirdDots radius r = 0.58*sqrt(v), dots under r 0.14 dropped.
import sys, json, math
import art
PX, W, H = art.load()
BX0, BY0, BX1 = 12, 70, 552
CW = (BX1 - BX0) / 35                      # one BirdDots cell, in picture pixels (15.43)
BEAK = ((433, 205), (541, 228))            # the beak in the picture; glyph.py leaves it out of the grid
def side(x, y): return (x - 10) * 5 - (y - 6.5) * 6
def part(x, y):                            # BirdFlight's split, in BirdDots units
    if y < 13.6 and x < 14.6 and side(x, y) < 0: return 'f'
    if y < 11.6 and x < 17.6 and side(x, y) >= 0 and not (x > 16.6 and y > 8.6): return 'n'
    return 'b'
def in_beak(px, py, cw):
    (ax, ay), (bx, by) = BEAK
    return px > ax - 4 and abs(py - (ay + (px - ax) * (by - ay) / (bx - ax))) < cw * 0.9
def grid(S, digits=3):
    cw = CW / S; cols, rows = 35 * S, 28 * S
    dens, parts = [], []
    for j in range(rows):
        dr, pr = [], []
        for i in range(cols):
            ax, ay = BX0 + i * cw, BY0 + j * cw
            tot = n = 0
            for y in range(int(ay), int(ay + cw) + 1):
                if 0 <= y < H:
                    for x in range(int(ax), int(ax + cw) + 1):
                        if 0 <= x < W: tot += 1 - PX[y][x]; n += 1
            v = min(1, max(0, tot / max(n, 1) - 0.12) / 0.88 * 1.7)
            bx, by = (i + .5) / S, (j + .5) / S
            beak = in_beak(ax + cw / 2, ay + cw / 2, CW)
            dr.append(round(v, digits) if digits is not None else v); pr.append('k' if beak else part(bx, by))
        dens.append(dr); parts.append(''.join(pr))
    return dens, parts
if __name__ == '__main__':
    S = int(sys.argv[1]); d, p = grid(S)
    json.dump({'scale': S, 'cols': 35 * S, 'rows': 28 * S, 'cell': 1 / S,
               'note': 'cell (i,j) centre is ((i+.5)/scale, (j+.5)/scale) in BirdDots units; parts: b body, f far wing, n near wing, k beak (left out of the coarse grid)',
               'density': d, 'parts': p}, open(sys.argv[2], 'w'))
