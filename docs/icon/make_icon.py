# Generates the SplitEar app icon SVG: two brain hemispheres wearing headphones.
# Usage: python3 make_icon.py splitear-icon.svg
import sys

out = sys.argv[1]
CX = 512          # centre line
GAP = 9           # half of the gap between hemispheres

# Lobes of the LEFT hemisphere (cx, cy, r); the right one is mirrored.
lobes = [(440, 370, 92), (360, 420, 92), (318, 515, 88), (350, 610, 90),
         (430, 668, 82), (470, 470, 110), (470, 580, 105)]

def circles(side):
    s = []
    for x, y, r in lobes:
        x = x if side < 0 else 2 * CX - x
        s.append(f'<circle cx="{x}" cy="{y}" r="{r}"/>')
    return "".join(s)

CURLS = [
    "M 503 335 C 470 338, 462 372, 432 366 S 396 342, 378 366",
    "M 298 362 C 322 382, 300 412, 332 428",
    "M 365 402 C 390 418, 420 400, 442 422",
    "M 503 438 C 482 430, 470 456, 448 446",
    "M 246 472 C 280 460, 300 492, 336 480 S 382 456, 410 476 S 442 502, 472 492",
    "M 280 562 C 310 546, 330 576, 360 566 S 400 546, 420 572",
    "M 503 560 C 476 556, 466 590, 440 600 S 402 620, 412 646",
    "M 298 642 C 328 636, 340 662, 366 656",
    "M 470 662 C 454 682, 482 700, 470 722",
    "M 378 720 C 400 700, 428 726, 452 706",
]

def mirror_path(d):
    out = []
    nums = d.replace(",", " ").split()
    coord = 0
    for tok in nums:
        try:
            v = float(tok)
            if coord % 2 == 0: v = 2 * CX - v
            out.append(f"{v:g}"); coord += 1
        except ValueError:
            out.append(tok)
    return " ".join(out)

def wrinkles(side):
    curls = "".join(f'<path d="{d if side < 0 else mirror_path(d)}"/>' for d in CURLS)
    return curls

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <!-- SplitEar app icon, brain hemispheres wearing headphones. Original artwork, MIT licensed. -->
  <defs>
    <linearGradient id="tile" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#EEF0FA"/>
    </linearGradient>
    <filter id="tileShadow" x="-20%" y="-20%" width="140%" height="150%">
      <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#2B1A66" flood-opacity="0.28"/>
    </filter>
    <linearGradient id="left" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#5B8CFF"/><stop offset="1" stop-color="#2346D6"/>
    </linearGradient>
    <linearGradient id="right" x1="1" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FF62D4"/><stop offset="1" stop-color="#8A3CF0"/>
    </linearGradient>
    <radialGradient id="shine" cx="0.35" cy="0.25" r="0.7">
      <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.14"/>
      <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
    </radialGradient>
    <clipPath id="leftSide"><rect x="0" y="0" width="{CX - GAP}" height="1024"/></clipPath>
    <clipPath id="rightSide"><rect x="{CX + GAP}" y="0" width="{1024 - CX - GAP}" height="1024"/></clipPath>
    <clipPath id="leftBrain">{circles(-1)}</clipPath>
    <clipPath id="rightBrain">{circles(1)}</clipPath>
    <filter id="brainShadow" x="-20%" y="-20%" width="140%" height="150%">
      <feDropShadow dx="0" dy="12" stdDeviation="16" flood-color="#4B2FC0" flood-opacity="0.35"/>
    </filter>
    <linearGradient id="phones" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#3A3170"/><stop offset="1" stop-color="#1C1640"/>
    </linearGradient>
    <filter id="phonesShadow" x="-30%" y="-30%" width="160%" height="170%">
      <feDropShadow dx="0" dy="8" stdDeviation="10" flood-color="#24105E" flood-opacity="0.35"/>
    </filter>
  </defs>

  <rect x="100" y="100" width="824" height="824" rx="190" fill="url(#tile)" filter="url(#tileShadow)"/>

  <!-- Hemispheres -->
  <g filter="url(#brainShadow)">
    <g clip-path="url(#leftSide)"><g clip-path="url(#leftBrain)">
      <rect x="200" y="260" width="320" height="520" fill="url(#left)"/>
      <rect x="200" y="260" width="320" height="520" fill="url(#shine)"/>
      <g fill="none" stroke="#14237A" stroke-opacity="0.55" stroke-width="11" stroke-linecap="round">{wrinkles(-1)}</g>
    </g></g>
    <g clip-path="url(#rightSide)"><g clip-path="url(#rightBrain)">
      <rect x="504" y="260" width="320" height="520" fill="url(#right)"/>
      <rect x="504" y="260" width="320" height="520" fill="url(#shine)"/>
      <g fill="none" stroke="#5A157F" stroke-opacity="0.55" stroke-width="11" stroke-linecap="round">{wrinkles(1)}</g>
    </g></g>
  </g>

  <!-- Headphones over the brain -->
  <g filter="url(#phonesShadow)">
    <path d="M 252 560 L 252 500 A 260 260 0 0 1 772 500 L 772 560"
          fill="none" stroke="url(#phones)" stroke-width="30" stroke-linecap="round"/>
    <rect x="200" y="500" width="96" height="190" rx="46" fill="url(#phones)"/>
    <rect x="728" y="500" width="96" height="190" rx="46" fill="url(#phones)"/>
  </g>
</svg>
'''
open(out, "w").write(svg)
print("wrote", out)
