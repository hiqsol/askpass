#!/usr/bin/env python3
"""Draw docs/screenshot.png: herdr with the askpass split, big type, made-up
content (user dev, host devbox, project webapp). Fonts: JetBrains Mono (Nerd
Font) and DejaVu Sans; override with MONO, MONO_BOLD, SANS, SANS_BOLD."""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

HOME = os.path.expanduser("~")
JB = HOME + "/.local/share/fonts/JetBrainsMono/JetBrainsMonoNerdFontMono-"
DJ = "/usr/share/fonts/truetype/dejavu/DejaVuSans"
SIZE = 27
mono = ImageFont.truetype(os.environ.get("MONO", JB + "Regular.ttf"), SIZE)
mono_b = ImageFont.truetype(os.environ.get("MONO_BOLD", JB + "Bold.ttf"), SIZE)
sans = ImageFont.truetype(os.environ.get("SANS", DJ + ".ttf"), 25)
sans_b = ImageFont.truetype(os.environ.get("SANS_BOLD", DJ + "-Bold.ttf"), 27)
legend_f = ImageFont.truetype(os.environ.get("SANS", DJ + ".ttf"), 28)
symbols = ImageFont.truetype(os.environ.get("SYMBOLS", DJ + ".ttf"), SIZE)  # ◐ ✻

CW = mono.getlength("M")
LH = round(SIZE * 1.42)
COLS, ROWS = 100, 24
PAD = 14
W = round(COLS * CW) + 2 * PAD
TERM_H = ROWS * LH + 2 * PAD
LEGEND_H = 160
H = TERM_H + LEGEND_H

BG, SIDE_BG, BAR_BG = "#0f1117", "#151821", "#1b1f2a"
FG, DIM, FAINT = "#d7dae0", "#7f8796", "#3a404d"
RED, GREEN, YELLOW, CYAN, BLUE = "#ff5f5f", "#7bd88f", "#ffd866", "#6cd3e0", "#78a9ff"
PURPLE, ORANGE = "#a68bff", "#ff9e3b"

img = Image.new("RGB", (W, H), BG)
d = ImageDraw.Draw(img)


def xy(col, row):
    return PAD + col * CW, PAD + row * LH


def put(col, row, text, color=FG, bold=False, bg=None):
    x, y = xy(col, row)
    if bg:
        d.rectangle([x, y, x + len(text) * CW, y + LH], fill=bg)
    f = mono_b if bold else mono
    for i, ch in enumerate(text):  # cell by cell: box drawing lines up
        g = symbols if ch in "◐✻" else f
        d.text((x + i * CW, y + (LH - SIZE) / 2 - 2), ch, font=g, fill=color)


SIDE = 24  # sidebar columns
MAIN = SIDE + 2
d.rectangle([0, 0, xy(SIDE, 0)[0], TERM_H], fill=SIDE_BG)
d.rectangle([xy(SIDE, 0)[0], 0, W, PAD + LH], fill=BAR_BG)

# tab bar
put(MAIN, 0, " 1 ", DIM)
put(MAIN + 4, 0, " 2 ", "#ffffff", True, bg=PURPLE)
put(MAIN + 8, 0, " 3 ", DIM)
put(MAIN + 12, 0, "+", DIM)
put(COLS - 13, 0, "devbox 14:05", DIM)

# sidebar: workspaces, then agents
put(1, 0, "workspaces", BLUE)
rows = [
    ("▾ ", "✕ ", RED, "webapp", True), ("      ", "", None, "main", False),
    ("▾ ", "○ ", GREEN, "api", False), ("      ", "", None, "main", False),
    ("▾ ", "○ ", GREEN, "docs", False), ("      ", "", None, "main", False),
]
for i, (arrow, mark, color, name, cur) in enumerate(rows):
    r = 2 + i
    if cur:
        d.rectangle([xy(0, r)[0] + 4, xy(0, r)[1], xy(SIDE - 1, r + 2)[0], xy(0, r + 2)[1]], fill="#232838")
    put(1, r, arrow, FG)
    put(3, r, mark, color)
    put(5, r, name, DIM if not mark else FG, bold=cur)
put(1, 9, "agents", BLUE)
agents = [("✕", RED, "sudo", "webapp · 2"), ("◐", YELLOW, "claude", "webapp · 2"), ("✓", GREEN, "claude", "api · 1")]
for i, (mark, color, who, where) in enumerate(agents):
    put(1, 11 + 2 * i, mark, color)
    put(3, 11 + 2 * i, who, FG, bold=i == 0)
    put(3, 12 + 2 * i, where, DIM)
x = xy(SIDE, 0)[0] + CW / 2
d.line([x, 0, x, TERM_H], fill=FAINT, width=2)

# the askpass split: frame, why/who, command, prompt
FW = COLS - MAIN - 1  # frame width in cells
top = 2
fx0, fy0 = xy(MAIN, top)
fx1, fy1 = xy(MAIN + FW, top + 8)
d.rounded_rectangle([fx0 + CW / 2, fy0 + LH / 2, fx1 - CW / 2, fy1 - LH / 2], 10, outline=RED, width=3)
put(MAIN + 2, top, " sudo ", RED, True, bg=BG)
body = [
    [("why:", CYAN, False), ("  Install the OpenSSL headers to build the app", FG, False)],
    [("who:", CYAN, False), ("  claude on devbox in ~/src/webapp", FG, False)],
    [],
    [("sudo apt install -y libssl-dev pkg-config", FG, True)],
    [],
    [("Password for dev: ", YELLOW, True)],
]
for i, spans in enumerate(body):
    r = top + 1 + i
    c = MAIN + 2
    for text, color, bold in spans:
        put(c, r, text, color, bold)
        c += len(text)
    if i == len(body) - 1:  # the cursor
        cx, cy = xy(c, r)
        d.rectangle([cx, cy + 4, cx + CW - 2, cy + LH - 4], fill=FG)

# the pane split line, then Claude below, waiting on sudo
sep = top + 8
hline = lambda r: d.line([xy(MAIN, r)[0], xy(0, r)[1] + LH / 2, W, xy(0, r)[1] + LH / 2], fill=FAINT, width=2)
hline(sep)
claude = [
    (2, [("● ", FG, False), ("The build needs the OpenSSL headers. Installing them:", FG, False)]),
    (4, [("● ", GREEN, False), ("Bash", FG, True), ("(sudo apt install -y libssl-dev pkg-config)", FG, False)]),
    (5, [("  └  ", DIM, False), ("Running…", DIM, False)]),
    (7, [("✻ ", ORANGE, False), ("Waiting for the sudo password… (12s)", ORANGE, False)]),
]
for dr, spans in claude:
    c = MAIN
    for text, color, bold in spans:
        put(c, sep + dr, text, color, bold)
        c += len(text)
hline(sep + 9)
put(MAIN, sep + 10, "> ", DIM)

# herdr's alert (a desktop notification)
tx, ty, tw, th = 26, TERM_H - 172, 470, 150
d.rounded_rectangle([tx + 4, ty + 6, tx + tw + 4, ty + th + 6], 14, fill="#05060a")
d.rounded_rectangle([tx, ty, tx + tw, ty + th], 14, fill="#262b38", outline="#3d4456", width=2)
d.text((tx + 22, ty + 16), "Herdr", font=sans, fill=DIM)
d.line([tx + 22, ty + 52, tx + tw - 22, ty + 52], fill=BLUE, width=3)
d.text((tx + 22, ty + 66), "sudo needs attention", font=sans_b, fill="#ffffff")
d.text((tx + 22, ty + 106), "webapp · 1 · 2", font=sans, fill=FG)


# numbered callouts and their legend
def badge(cx, cy, n):
    r = 21
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=ORANGE, outline=BG, width=3)
    d.text((cx, cy + 1), str(n), font=sans_b, fill="#16130c", anchor="mm")


bx, by = xy(SIDE - 3, 2)
badge(bx, by + LH / 2, 1)
bx, by = xy(SIDE - 3, 11)
badge(bx, by + LH / 2, 1)
badge(tx + tw - 8, ty + 8, 2)
bx, by = xy(COLS - 2, top)
badge(bx - 6, by + LH / 2, 3)

d.rectangle([0, TERM_H, W, H], fill="#090a0e")
legend = [
    "A red cross marks the pane, tab and workspace where sudo waits",
    "herdr's alert says where: workspace webapp (1), tab 2",
    "The prompt opens above the pane that ran sudo: why, who, what",
]
for i, text in enumerate(legend):
    y = TERM_H + 30 + i * 40
    badge(PAD + 24, y + 4, i + 1)
    d.text((PAD + 60, y - 13), text, font=legend_f, fill=FG)

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "screenshot.png")
img.save(out, optimize=True)
print(out, img.size)
