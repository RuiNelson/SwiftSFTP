#!/usr/bin/env python3
"""Generate the animated benchmark charts of the README (Documentation/benchmark-{upload,download}.svg).

Each configuration is a dot running back and forth along a track. The first row of each chart is the baseline: the raw
TCP throughput iperf3 measured over the same link in the same direction. Every row shows its throughput as a percentage
of the baseline, and its dot's speed is proportional to its throughput: the baseline's dot makes one round trip (there
and back) per second. Update the numbers in CHARTS from a new benchmark and iperf3 run, then run this script from
anywhere:

    python3 Scripts/generate-benchmark-charts.py [output-directory]
"""

import sys
from pathlib import Path

OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "Documentation"

FONT = '-apple-system,BlinkMacSystemFont,"SF Pro Display","SF Pro Text","Helvetica Neue",Arial,sans-serif'

# name, throughput in MiB/s, series class. The first row is the iperf3 baseline. iperf3 reports Mbit/s (10^6 bits).
CHARTS = {
    "upload": ("Upload Throughput", [
        ("IPERF3 · RAW TCP", 209e6 / 8 / 1_048_576, "gray"),
        ("SWIFTSFTP · 1 CONNECTION", 24.88, "orange"),
        ("SWIFTSFTP · SWARM OF 3", 25.59, "violet"),
        ("CITADEL", 4.94, "blue"),
    ]),
    "download": ("Download Throughput", [
        ("IPERF3 · RAW TCP", 191e6 / 8 / 1_048_576, "gray"),
        ("SWIFTSFTP · 1 CONNECTION", 22.53, "orange"),
        ("SWIFTSFTP · SWARM OF 3", 22.38, "violet"),
        ("CITADEL", 7.90, "blue"),
    ]),
}

# The card is at most 380 px wide; everything else is laid out from this width. Its height follows the number of rows.
WIDTH = 380
MARGIN = 8  # between the SVG's edge and the card
PAD = 24  # between the card's edge and its content
LEFT, RIGHT = MARGIN + PAD, WIDTH - MARGIN - PAD
TRACK_X, TRACK_W, TRACK_H = LEFT, RIGHT - LEFT, 20
ROW_TOP, ROW_PITCH = 116, 108
# From the last row's name to the bottom of the SVG.
ROW_TAIL = 104
FILE_MIB = 100
DOT_R = 7
# The dot's centre runs from the track's left cap to its right cap.
TRAVEL = TRACK_W - TRACK_H


def text(x, y, cls, size, weight, body, anchor=None, spacing=None):
    a = f' text-anchor="{anchor}"' if anchor else ""
    s = f' letter-spacing="{spacing}"' if spacing else ""
    return (f'<text x="{x}" y="{y}"{a} font-family=\'{FONT}\' font-size="{size}" '
            f'font-weight="{weight}"{s} class="{cls}">{body}</text>')


def build(title, rows):
    height = ROW_TOP + (len(rows) - 1) * ROW_PITCH + ROW_TAIL
    out = []
    out.append(f'<svg viewBox="0 0 {WIDTH} {height}" width="{WIDTH}" height="{height}" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="{title}">')
    out.append("""<style>    .surface { fill: #fcfcfb; }
    .card-stroke { stroke: rgba(11,11,11,0.10); }
    .ink { fill: #0b0b0b; }
    .secondary { fill: #52514e; }
    .muted { fill: #898781; }
    .track { fill: #eeede7; }
    .series-orange { fill: #eb6834; }
    .series-blue { fill: #2a78d6; }
    .series-violet { fill: #7b4fd1; }
    .series-gray { fill: #898781; }
    .dot { animation-name: cross; animation-timing-function: linear; animation-iteration-count: infinite; animation-direction: alternate; }
    @keyframes cross { from { transform: translateX(0); } to { transform: translateX(%(travel)dpx); } }
    @media (prefers-reduced-motion: reduce) { .dot { animation: none; transform: translateX(%(travel)dpx); } }
    @media (prefers-color-scheme: dark) {
      .surface { fill: #1a1a19; }
      .card-stroke { stroke: rgba(255,255,255,0.10); }
      .ink { fill: #ffffff; }
      .secondary { fill: #c3c2b7; }
      .muted { fill: #898781; }
      .track { fill: #2c2c2a; }
      .series-orange { fill: #d95926; }
      .series-blue { fill: #3987e5; }
      .series-violet { fill: #9a75e8; }
      .series-gray { fill: #a3a29b; }
    }</style>""" % {"travel": TRAVEL})
    out.append(f'<rect x="{MARGIN}" y="{MARGIN}" width="{WIDTH - 2 * MARGIN}" height="{height - 2 * MARGIN}" rx="24" ry="24" class="surface card-stroke" stroke-width="1"/>')
    mid = WIDTH / 2
    out.append(text(mid, 42, "ink", 21, 700, title, "middle", "-0.02em"))
    out.append(text(mid, 61, "muted", 10.5, 600, "100 MiB FILE · BEST OF 3 RUNS", "middle", "0.09em"))
    out.append(text(mid, 76, "muted", 10.5, 600, "BASELINE DOT = 1 ROUND TRIP PER SECOND", "middle", "0.09em"))

    baseline = rows[0][1]
    for i, (name, rate, series) in enumerate(rows):
        secs = FILE_MIB / rate
        y = ROW_TOP + i * ROW_PITCH
        out.append(text(LEFT, f"{y:.2f}", "secondary", 11, 700, name, spacing="0.07em"))
        out.append(text(LEFT, f"{y + 24:.2f}", "ink", 17, 700, f"{rate:.2f} MiB/s", spacing="-0.01em"))
        if i == 0:
            out.append(text(RIGHT, f"{y + 24:.2f}", "muted", 11, 700, "BASELINE · 100%", "end", "0.06em"))
        else:
            out.append(text(RIGHT, f"{y + 24:.2f}", "secondary", 12, 700, f"{rate / baseline * 100:.1f}%", "end"))
        ty = y + 36
        out.append(f'<rect x="{TRACK_X}" y="{ty:.2f}" width="{TRACK_W}" height="{TRACK_H}" '
                   f'rx="{TRACK_H // 2}" ry="{TRACK_H // 2}" class="track"/>')
        # The animation alternates direction, so its duration is one crossing: half a round trip.
        crossing = baseline / rate / 2
        cx = TRACK_X + TRACK_H // 2
        cy = ty + TRACK_H / 2
        out.append(f'<circle cx="{cx}" cy="{cy:.2f}" r="{DOT_R}" class="dot series-{series}" '
                   f'style="animation-duration:{crossing:.3f}s"/>')
        out.append(text(LEFT, f"{ty + 40:.2f}", "muted", 11.5, 500, f"{secs:.3f} s per {FILE_MIB} MiB"))
    out.append("</svg>")
    return "\n".join(out) + "\n"


for key, (title, rows) in CHARTS.items():
    (OUT / f"benchmark-{key}.svg").write_text(build(title, rows))
    print("wrote", OUT / f"benchmark-{key}.svg")
