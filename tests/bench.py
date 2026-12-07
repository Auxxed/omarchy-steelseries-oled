#!/usr/bin/python3 -I
"""Reproducible baseline/after benchmark for omarchy-steelseries-oled."""
import os
import pathlib
import sys
import time

sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import apply
import make_gif
import make_screensaver as ms


def bench(name, fn, iters=100, warmup=5):
    for _ in range(warmup):
        fn()
    t0 = time.perf_counter()
    for _ in range(iters):
        fn()
    dt = (time.perf_counter() - t0) / iters * 1000.0
    print(f"{name:34s} {dt:9.4f} ms/op ({iters} iters)")
    return dt


def main():
    blob = (ROOT / "assets" / "omarchy-oled-128x40.bin").read_bytes()
    pix = make_gif.unpack(blob)

    canvas = apply.Canvas()
    canvas.rect(0, 0, 128, 40, fill=False)
    canvas.rect(4, 4, 60, 20, fill=True)

    # Synthetic 128x20 colored ANSI frame for make_screensaver
    row = "".join(
        f"\x1b[38;2;{(x * 7) % 256};200;180m" + ("\u2588" if (x % 3) else "\u2580")
        for x in range(128)
    ) + "\x1b[0m\r\n"
    ansi_chunk = (row * 20).encode("utf-8")
    parsed_grid = ms.parse_frame(ansi_chunk, 20)

    # Plain-run ANSI chunk (realistic ttfx where same color spans a run)
    run_row = ("\x1b[38;2;240;220;200m" + ("\u2588\u2580\u2584 " * 8)) * 4 + "\x1b[0m\r\n"
    run_chunk = (run_row * 20).encode("utf-8")

    bench("make_gif.pack", lambda: make_gif.pack(pix), iters=200)
    bench("make_gif.unpack", lambda: make_gif.unpack(blob), iters=200)
    bench("make_gif.build_spin", lambda: make_gif.build_spin(pix), iters=10, warmup=2)
    bench("make_gif.build_waves", lambda: make_gif.build_waves(pix), iters=10, warmup=2)
    bench("make_gif.build_frames", lambda: make_gif.build_frames(pix), iters=10, warmup=2)
    bench("apply.Canvas.pack", lambda: canvas.pack(), iters=400)
    bench("apply.invert_payload(640B)", lambda: apply.invert_payload(blob), iters=2000)
    bench("ms.parse_frame(per-cell)", lambda: ms.parse_frame(ansi_chunk, 20), iters=100)
    bench("ms.parse_frame(runs)", lambda: ms.parse_frame(run_chunk, 20), iters=100)
    bench("ms.rasterise(128x20)", lambda: ms.rasterise(parsed_grid, 128, 20), iters=100)


if __name__ == "__main__":
    main()
