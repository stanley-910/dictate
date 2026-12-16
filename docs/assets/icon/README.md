# Hummingbird icon sources

`art.bmp` is the black hummingbird that both icons are screened from. Everything else here
turns it into dots.

| File | Makes |
| --- | --- |
| `build-appicon.sh` | `Resources/AppIcon.icns` and `AppIconNight.icns`. Runs `appicon.py`, then `render.swift`, then `iconutil`. |
| `appicon.py` | The app icon's dots: a halftone over the art with coral round the heart. 16 and 32 pt use the coarser screen (pitch 22); 128 pt and up use pitch 19. |
| `render.swift` | Draws those dots into the iconset PNGs at every size. |
| `menubar.py` | The `coarse` and `fine` lists in `Sources/hum/BirdDots.swift`. Paste its output over them. |
| `finegrid.py` | The menu bar bird's density grid at any scale (`python3 finegrid.py 2 out.json`), with each cell tagged body, far wing, near wing or beak. |
| `birdart.py` | `Sources/hum/BirdArt.swift`: the art at twice the menu bar's screen, for the recording bird (`python3 birdart.py > ../../../Sources/hum/BirdArt.swift`). |

## The menu bar mapping

The bird's box in the picture runs from (12, 70) to (552, 505) px. It's split into 35 square
cells across, giving 28 rows.

- **Density:** v = min(1, max(0, darkness − 0.12) / 0.88 × 1.7)
- **Dot radius:** 0.58 √v. Dots smaller than 0.14 are dropped.

## The beak

In both icons the grid leaves the beak out. Instead, its dots are laid along the beak's own
line, so it never steps down a row:

- The first dot sits against the face and matches the face dots in size and spacing.
- Each next dot is a little smaller and closer, down to a point.

Two other beaks were tried and turned down:

- a fine mesh, which looked messy at the face and like a toucan when thicker
- a visible eye, which looked creepy
