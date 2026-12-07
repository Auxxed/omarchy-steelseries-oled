#!/usr/bin/python3 -I
"""Build the looping 128x40 1-bit Omarchy OLED GIF from the static wordmark.

Stdlib for the frame data. ImageMagick (`magick`) writes the .gif preview.
"""
from __future__ import annotations

import itertools
import math
import os
import struct
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

W, H = 128, 40
ROW_BYTES = W // 8
PAYLOAD = W * H // 8
_BIT_TO_ASCII = bytes([48] + [49] * 255)
_INVERT_TABLE = bytes(range(255, -1, -1))
_UNPACK_BYTE = tuple(tuple((b >> s) & 1 for s in range(7, -1, -1)) for b in range(256))
HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "assets")
BIN_PATH = os.path.join(ASSETS, "omarchy-oled-128x40.bin")
FRAMES_PATH = os.path.join(ASSETS, "omarchy-oled-128x40.frames")
GIF_PATH = os.path.join(ASSETS, "omarchy-oled-128x40.gif")
STATIC_FRAMES = os.path.join(ASSETS, "omarchy-oled-static.frames")
SPIN_FRAMES = os.path.join(ASSETS, "omarchy-oled-spin.frames")
SPIN_GIF = os.path.join(ASSETS, "omarchy-oled-spin.gif")
WAVES_FRAMES = os.path.join(ASSETS, "omarchy-oled-waves.frames")
WAVES_GIF = os.path.join(ASSETS, "omarchy-oled-waves.gif")
DELAY_MS = 100
SPIN_DELAY_MS = 70
WAVES_DELAY_MS = 60
MAGIC = b"OLEDGIF1"
MAGICK = "/usr/bin/magick"

# Ink bounding boxes for O M A R C H Y on the current 128x40 wordmark.
LETTERS = [
    (3, 16),
    (20, 41),
    (44, 58),
    (60, 74),
    (78, 93),
    (95, 109),
    (111, 124),
]


def unpack(data: bytes) -> list[list[int]]:
    if len(data) < PAYLOAD:
        raise ValueError(f"expected at least {PAYLOAD} bytes, got {len(data)}")
    lut = _UNPACK_BYTE.__getitem__
    chain = itertools.chain.from_iterable
    return [list(chain(map(lut, data[y * ROW_BYTES:(y + 1) * ROW_BYTES]))) for y in range(H)]


def pack_flat(buf: bytes | bytearray) -> bytes:
    if len(buf) != W * H:
        raise ValueError(f"expected {W * H} pixels, got {len(buf)}")
    return int(buf.translate(_BIT_TO_ASCII), 2).to_bytes(PAYLOAD, "big")


def pack(pix: list[list[int]]) -> bytes:
    try:
        flat = b"".join(map(bytes, pix))
    except ValueError:
        flat = b"".join(bytes(1 if v else 0 for v in row) for row in pix)
    return pack_flat(flat)


def blank() -> list[list[int]]:
    return [[0] * W for _ in range(H)]


def copy_cols(src: list[list[int]], x0: int, x1: int, dst: list[list[int]]) -> None:
    lo = max(0, x0)
    hi = min(W - 1, x1)
    if lo > hi:
        return
    hi1 = hi + 1
    for y in range(H):
        dst[y][lo:hi1] = src[y][lo:hi1]


def draw_cursor(pix: list[list[int]], x: int, y0: int = 10, y1: int = 28) -> None:
    x0 = max(0, min(W - 3, x))
    lo = max(0, y0)
    hi = min(H - 1, y1)
    bar = [1, 1, 1]
    for y in range(lo, hi + 1):
        pix[y][x0:x0 + 3] = bar


def segment_letters(pix: list[list[int]]) -> list[tuple[int, int]]:
    """Group ink into column runs so typewriter/spin/waves can animate
    arbitrary rendered text the same way they animate the fixed wordmark."""
    col_ink = [any(pix[y][x] for y in range(H)) for x in range(W)]
    boxes: list[tuple[int, int]] = []
    x = 0
    while x < W:
        if col_ink[x]:
            x0 = x
            while x < W and col_ink[x]:
                x += 1
            boxes.append((x0, x - 1))
        else:
            x += 1
    return boxes or [(0, W - 1)]


def ink_row_bounds(pix: list[list[int]]) -> tuple[int, int]:
    rows = [y for y in range(H) if any(pix[y])]
    if not rows:
        return (10, 28)
    return (min(rows), max(rows))


def clone(pix: list[list[int]]) -> list[list[int]]:
    return [row[:] for row in pix]


def typewriter(
    src: list[list[int]],
    letters: list[tuple[int, int]] = LETTERS,
    cursor_rows: tuple[int, int] = (10, 28),
) -> list[bytes]:
    frames: list[bytes] = []
    shown = blank()
    blank_packed = pack(shown)
    frames.extend([blank_packed] * 3)
    if not letters:
        return frames
    for i, (x0, x1) in enumerate(letters):
        copy_cols(src, x0, x1, shown)
        with_cursor = clone(shown)
        if i + 1 < len(letters):
            draw_cursor(with_cursor, letters[i + 1][0], *cursor_rows)
        else:
            draw_cursor(with_cursor, letters[-1][1] + 2, *cursor_rows)
        frames.append(pack(with_cursor))
        frames.append(pack(shown))
    # Two cursor blinks on the finished wordmark.
    cursor = clone(src)
    draw_cursor(cursor, letters[-1][1] + 2, *cursor_rows)
    p_cursor = pack(cursor)
    p_src = pack(src)
    frames.extend([p_cursor, p_src, p_cursor, p_src])
    return frames


def hold(src: list[list[int]], n: int) -> list[bytes]:
    return [pack(src)] * max(0, n)


def scanline(src: list[list[int]]) -> list[bytes]:
    base = pack(src)
    frames: list[bytes] = []
    for y0 in range(0, H, 4):
        s = y0 * ROW_BYTES
        e = min(H, y0 + 3) * ROW_BYTES
        frames.append(base[:s] + base[s:e].translate(_INVERT_TABLE) + base[e:])
    return frames


def wipe_out(src: list[list[int]], steps: int = 12) -> list[bytes]:
    frames: list[bytes] = []
    for i in range(1, steps + 1):
        cut = int(W * i / steps)
        zeros = [0] * cut
        pix = [zeros + row[cut:] for row in src]
        frames.append(pack(pix))
    frames.extend([bytes(PAYLOAD)] * 3)
    return frames


def plot(pix: list[list[int]], x: int, y: int) -> None:
    if 0 <= x < W and 0 <= y < H:
        pix[y][x] = 1


def blit_letter_spin(
    src: list[list[int]],
    x0: int,
    x1: int,
    dst: list[list[int]],
    theta: float,
    dy: int = 0,
) -> None:
    width = x1 - x0 + 1
    cx = (x0 + x1) / 2.0
    c = math.cos(theta)
    scale = abs(c)
    back = c < 0
    sink = int(round((1.0 - scale) * 1.5))
    y_start = max(0, dy - sink)
    y_end = min(H, H + dy - sink)
    if scale < 0.14:
        spine = int(round(cx))
        spine2 = spine + (1 if back else -1)
        in1 = 0 <= spine < W
        in2 = 0 <= spine2 < W
        lo = max(0, x0)
        hi1 = min(W, x1 + 1)
        for y in range(y_start, y_end):
            if any(src[y - dy + sink][lo:hi1]):
                row = dst[y]
                if in1:
                    row[spine] = 1
                if in2:
                    row[spine2] = 1
        return
    new_w = max(1, int(round(width * scale)))
    denom = max(1, new_w - 1)
    half = (new_w - 1) / 2.0
    w_m1 = width - 1
    pairs = []
    for i in range(new_w):
        t = i / denom
        src_x = int(round(x1 - t * w_m1 if back else x0 + t * w_m1))
        dst_x = int(round(cx - half + i))
        if 0 <= src_x < W and 0 <= dst_x < W:
            pairs.append((src_x, dst_x))
    for y in range(y_start, y_end):
        srow = src[y - dy + sink]
        drow = dst[y]
        for sx, dx in pairs:
            if srow[sx]:
                drow[dx] = 1


def compose_spin(
    src: list[list[int]], thetas: list[float], letters: list[tuple[int, int]] = LETTERS
) -> list[list[int]]:
    pix = blank()
    for (x0, x1), theta in zip(letters, thetas):
        blit_letter_spin(src, x0, x1, pix, theta)
    return pix


def build_spin(src: list[list[int]], letters: list[tuple[int, int]] = LETTERS) -> list[bytes]:
    frames: list[bytes] = []
    n_letters = len(letters)
    steps = 12
    # Cascade: each letter takes a full turn, slightly staggered.
    stagger = 2
    cascade = stagger * (n_letters - 1) + steps
    for n in range(cascade):
        thetas = []
        for i in range(n_letters):
            local = n - i * stagger
            if local < 0:
                thetas.append(0.0)
            elif local < steps:
                thetas.append(2 * math.pi * local / steps)
            else:
                thetas.append(0.0)
        frames.append(pack(compose_spin(src, thetas, letters)))
    frames.extend(hold(src, 4))
    # Whole word tumble, two turns.
    together = 16
    for n in range(together * 2):
        theta = 2 * math.pi * n / together
        thetas = [theta + i * 0.18 for i in range(n_letters)]
        frames.append(pack(compose_spin(src, thetas, letters)))
    frames.extend(hold(src, 6))
    return frames


def blit_letter_shift(
    src: list[list[int]], x0: int, x1: int, dst: list[list[int]], dy: int
) -> None:
    lo = max(0, x0)
    hi1 = min(W, x1 + 1)
    y_start = max(0, dy)
    y_end = min(H, H + dy)
    for y in range(y_start, y_end):
        srow = src[y - dy]
        drow = dst[y]
        for x in range(lo, hi1):
            if srow[x]:
                drow[x] = 1


def compose_wave(
    src: list[list[int]], dys: list[int], letters: list[tuple[int, int]] = LETTERS
) -> list[list[int]]:
    pix = blank()
    for (x0, x1), dy in zip(letters, dys):
        blit_letter_shift(src, x0, x1, pix, dy)
    return pix


def build_waves(
    src: list[list[int]], letters: list[tuple[int, int]] = LETTERS, cycles: int = 2
) -> list[bytes]:
    frames: list[bytes] = []
    n_letters = len(letters)
    if n_letters == 0:
        return hold(src, 6)
    steps = 24
    amplitude = 4
    phase_step = (2 * math.pi / n_letters) * 1.1
    for n in range(steps * cycles):
        t = 2 * math.pi * n / steps
        dys = [int(round(amplitude * math.sin(t - i * phase_step))) for i in range(n_letters)]
        frames.append(pack(compose_wave(src, dys, letters)))
    frames.extend(hold(src, 6))
    return frames


def build_frames(
    src: list[list[int]],
    letters: list[tuple[int, int]] = LETTERS,
    cursor_rows: tuple[int, int] = (10, 28),
) -> list[bytes]:
    frames: list[bytes] = []
    frames.extend(typewriter(src, letters, cursor_rows))
    frames.extend(hold(src, 18))
    frames.extend(scanline(src))
    frames.extend(hold(src, 12))
    frames.extend(wipe_out(src))
    return frames


def write_frames_blob(frames: list[bytes], path: str, delay_ms: int = DELAY_MS) -> None:
    blob = MAGIC + struct.pack("<HH", len(frames), delay_ms) + b"".join(frames)
    with open(path, "wb") as fh:
        fh.write(blob)


def write_gif(frames: list[bytes], path: str, delay_ms: int = DELAY_MS) -> None:
    if not frames:
        return
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "all.gray")
        with open(raw, "wb") as fh:
            fh.write(b"".join(frames))
        subprocess.check_call(
            [
                MAGICK,
                "-size",
                f"{W}x{H}",
                "-depth",
                "1",
                f"gray:{raw}",
                "-set",
                "delay",
                str(max(1, delay_ms // 10)),
                "-loop",
                "0",
                "-colors",
                "2",
                path,
            ]
        )


def main() -> None:
    src = unpack(open(BIN_PATH, "rb").read())
    frames = build_frames(src)
    write_frames_blob(frames, FRAMES_PATH)
    write_gif(frames, GIF_PATH)
    print(f"wrote {len(frames)} frames ({DELAY_MS} ms) to {FRAMES_PATH}")
    print(f"wrote {GIF_PATH}")
    write_frames_blob([pack(src)], STATIC_FRAMES)
    print(f"wrote 1 static frame to {STATIC_FRAMES}")
    spin = build_spin(src)
    write_frames_blob(spin, SPIN_FRAMES, SPIN_DELAY_MS)
    write_gif(spin, SPIN_GIF, SPIN_DELAY_MS)
    print(f"wrote {len(spin)} frames ({SPIN_DELAY_MS} ms) to {SPIN_FRAMES}")
    print(f"wrote {SPIN_GIF}")
    waves = build_waves(src)
    write_frames_blob(waves, WAVES_FRAMES, WAVES_DELAY_MS)
    write_gif(waves, WAVES_GIF, WAVES_DELAY_MS)
    print(f"wrote {len(waves)} frames ({WAVES_DELAY_MS} ms) to {WAVES_FRAMES}")
    print(f"wrote {WAVES_GIF}")


if __name__ == "__main__":
    main()
