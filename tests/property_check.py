#!/usr/bin/python3 -I
"""Hypothesis property tests for omarchy-steelseries-oled."""
import math
import pathlib
import sys

sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from hypothesis import given, settings, strategies as st

import apply
import make_gif
import make_screensaver as ms


def naive_pack(pix):
    out = bytearray(make_gif.PAYLOAD)
    for y in range(make_gif.H):
        for x in range(make_gif.W):
            if pix[y][x]:
                i = y * make_gif.W + x
                out[i // 8] |= 1 << (7 - (i % 8))
    return bytes(out)


def naive_unpack(data):
    pix = [[0] * make_gif.W for _ in range(make_gif.H)]
    for y in range(make_gif.H):
        for x in range(make_gif.W):
            i = y * make_gif.W + x
            pix[y][x] = (data[i // 8] >> (7 - (i % 8))) & 1
    return pix


@settings(max_examples=80, deadline=None)
@given(st.binary(min_size=make_gif.PAYLOAD, max_size=make_gif.PAYLOAD))
def test_pack_unpack_invert_oracle(blob):
    pix = make_gif.unpack(blob)
    assert pix == naive_unpack(blob)
    assert make_gif.pack(pix) == blob
    inv = apply.invert_payload(blob)
    assert inv == bytes(b ^ 0xFF for b in blob)
    assert apply.invert_payload(inv) == blob


@settings(max_examples=80, deadline=None)
@given(
    st.lists(
        st.tuples(
            st.integers(-10, 138),
            st.integers(-10, 50),
            st.integers(-5, 60),
            st.integers(-5, 30),
            st.booleans(),
        ),
        max_size=12,
    )
)
def test_canvas_rect_and_pack_oracle(rects):
    c = apply.Canvas()
    ref = bytearray(apply.OLED_W * apply.OLED_H)
    for x, y, w, h, fill in rects:
        c.rect(x, y, w, h, fill=fill)
        for yy in range(max(0, y), min(apply.OLED_H, y + h)):
            for xx in range(max(0, x), min(apply.OLED_W, x + w)):
                edge = yy in (y, y + h - 1) or xx in (x, x + w - 1)
                if fill or edge:
                    ref[yy * apply.OLED_W + xx] = 1
    assert c.pix == ref
    ref_out = bytearray(apply.PAYLOAD_BYTES)
    for i, v in enumerate(ref):
        if v:
            ref_out[i >> 3] |= 0x80 >> (i & 7)
    assert c.pack() == bytes(ref_out)


@settings(max_examples=80, deadline=None)
@given(
    st.lists(st.tuples(st.integers(-5, 132), st.integers(-5, 132)), max_size=5),
    st.integers(-10, 50),
    st.integers(-10, 50),
)
def test_make_gif_edge_cases(raw_letters, y0, y1):
    blob = (ROOT / "assets" / "omarchy-oled-128x40.bin").read_bytes()
    pix = make_gif.unpack(blob)
    letters = [(min(a, b), max(a, b)) for a, b in raw_letters]
    for fn in (
        lambda: make_gif.typewriter(pix, letters, (y0, y1)),
        lambda: make_gif.build_waves(pix, letters, cycles=1),
        lambda: make_gif.build_spin(pix, letters),
    ):
        frames = fn()
        assert frames and all(len(f) == make_gif.PAYLOAD for f in frames)


@settings(max_examples=80, deadline=None)
@given(
    st.binary(max_size=400),
    st.integers(-5, 140),
    st.integers(-5, 45),
    st.integers(-5, 45),
)
def test_screensaver_parse_and_rasterise_no_crash(raw, cols, rows, top):
    # Including malformed SGR sequences like \x1b[38;2;;255;0m
    chunk = b"\x1b[38;2;;255;0m" + raw
    grid = ms.parse_frame(chunk, rows)
    assert len(grid) <= max(0, rows)
    out = ms.rasterise(grid, cols, rows, top)
    assert len(out) == make_gif.PAYLOAD


@settings(max_examples=100, deadline=None)
@given(st.integers(-5, 2000), st.integers(-5, 100))
def test_sampling_invariants(count, max_n):
    idx = ms.resample_indices(count)
    if count <= 0:
        assert idx == []
    else:
        assert idx[0] == 0 and (len(idx) == 1 or idx[-1] == count - 1)
        assert all(0 <= i < count for i in idx)
        assert idx == sorted(idx)

    frames = [bytes([i & 0xFF]) for i in range(max(0, count))]
    sampled = apply.sample_frames(frames, max_n)
    assert len(sampled) <= max(0, max_n)
    if frames and max_n >= 2 and len(frames) > max_n:
        assert sampled[0] == frames[0] and sampled[-1] == frames[-1]


@settings(max_examples=80, deadline=None)
@given(
    st.one_of(
        st.booleans(),
        st.floats(),
        st.integers(-10**9, 10**9),
        st.text(max_size=12),
        st.none(),
    )
)
def test_clamp_int_and_info_progress_guards(val):
    res = apply.clamp_int(val, 5, 95, 50)
    assert isinstance(res, int) and not isinstance(res, bool)
    assert 5 <= res <= 95
    if isinstance(val, bool) or (isinstance(val, float) and not math.isfinite(val)):
        assert res == 50

    info = apply.Info("media", labels=apply.Labels(render=lambda t, s: (0, 0, b"")))
    info.feed('{"media":{"title":"X","progress":true}}')
    assert info.media["progress"] == -1.0


def test_url_allowlist_and_glyphs_fit():
    for bad in (
        "http://www.nlog.us/a.gif",
        "https://www.nlog.us:8443/a.gif",
        "https://evil.example/a.gif",
        "https://user:pass@www.nlog.us/a.gif",
        "https://www.nlog.us:notaport/a.gif",
    ):
        try:
            apply.fetch_url_to_tmp(bad)
        except SystemExit:
            pass
        else:
            raise AssertionError(f"accepted disallowed url: {bad}")

    def fake_render(texts, size):
        return {
            t: (2 if t == "1" else 4, size, b"\x01" * ((2 if t == "1" else 4) * size))
            for t in texts
            if t not in ("(", ")")
        }

    g = apply.Glyphs(10, render=fake_render)
    for text in ("", "0", "10", "A B", "HASH (FLAVOR)", "ABCDEFGHIJKLMN"):
        assert g.measure(text) == g.text(text)[0]
        assert g.measure(text, tabular=True) == g.text(text, tabular=True)[0]
        for w in (-5, 0, 1, 10, 25, 100):
            fitted = g.fit(text, w)
            assert g.measure(fitted) <= max(0, w)


if __name__ == "__main__":
    test_pack_unpack_invert_oracle()
    test_canvas_rect_and_pack_oracle()
    test_make_gif_edge_cases()
    test_screensaver_parse_and_rasterise_no_crash()
    test_sampling_invariants()
    test_clamp_int_and_info_progress_guards()
    test_url_allowlist_and_glyphs_fit()
    print("ALL PROPERTY TESTS PASSED")
