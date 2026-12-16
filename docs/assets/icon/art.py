# The source picture: the black hummingbird the app icon and the menu bar bird are screened from.
import os, struct
HERE = os.path.dirname(os.path.abspath(__file__))
def load(p=os.path.join(HERE, 'art.bmp')):
    """Pixels as rows of luma, 0 (black) .. 1 (white), with the width and height."""
    b = open(p, 'rb').read(); off = struct.unpack_from('<I', b, 10)[0]; w, h = struct.unpack_from('<ii', b, 18)
    top = h < 0; h = abs(h); px = []
    for y in range(h):
        row = y if top else h - 1 - y; base = off + row * w * 4
        px.append([(0.114 * b[base + 4 * x] + 0.587 * b[base + 4 * x + 1] + 0.299 * b[base + 4 * x + 2]) / 255 for x in range(w)])
    return px, w, h
