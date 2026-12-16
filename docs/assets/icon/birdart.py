# python3 birdart.py > ../../../Sources/hum/BirdArt.swift : the art at twice the menu bar's screen, for the
# recording bird. Same mapping as BirdDots (finegrid.grid), each cell's density as two hex digits, and which
# cells are the beak; Swift splits the rest into body and wings by the coarse grid's cells.
import finegrid

S = 2
d, p = finegrid.grid(S, digits=None)
rows = ['        "' + ''.join(f'{min(255, round(v * 255)):02x}' for v in row) + '",' for row in d]
beak = ['        "' + ''.join('k' if c == 'k' else '.' for c in row) + '",' for row in p]
print(f'''// Made by docs/assets/icon/birdart.py from art.bmp. Do not edit by hand.

/// The hummingbird art screened at {S} cells to a `BirdDots` dot, for the recording
/// bird, which is drawn larger than the menu bar's: each cell's density (0...1) as two
/// hex digits, and which cells are the beak (k), screened from the art as it is.
enum BirdArt {{
    static let scale = {S}
    static let cols = {35 * S}, rows = {28 * S}
    static let density: [String] = [
{chr(10).join(rows)}
    ]
    static let beak: [String] = [
{chr(10).join(beak)}
    ]
}}''')
