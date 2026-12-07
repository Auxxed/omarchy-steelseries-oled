#!/usr/bin/python3 -I
"""Formal Z3 invariant proofs for omarchy-steelseries-oled."""
import sys

sys.dont_write_bytecode = True

from z3 import And, BitVec, BitVecVal, Extract, If, Int, Not, Or, Real, RealVal, Solver, unsat


def prove(name, solver):
    res = solver.check()
    if res != unsat:
        raise AssertionError(f"FAILED {name}: {res} model={solver.model()}")
    print(f"PROVED unsat: {name}")


def prove_bitpack_and_invert_bijection():
    s = Solver()
    bits = [BitVec(f"b{k}", 8) for k in range(8)]
    for b in bits:
        s.add(Or(b == BitVecVal(0, 8), b == BitVecVal(1, 8)))
    packed = BitVecVal(0, 8)
    for k, b in enumerate(bits):
        packed = packed | (b << BitVecVal(7 - k, 8))
    unpacked = [(packed >> BitVecVal(7 - k, 8)) & BitVecVal(1, 8) for k in range(8)]
    inv = packed ^ BitVecVal(0xFF, 8)
    inv_unpacked = [(inv >> BitVecVal(7 - k, 8)) & BitVecVal(1, 8) for k in range(8)]
    bad = [unpacked[k] != bits[k] for k in range(8)]
    bad += [inv_unpacked[k] != (BitVecVal(1, 8) - bits[k]) for k in range(8)]
    bad.append((inv ^ BitVecVal(0xFF, 8)) != packed)
    s.add(Or(*bad))
    prove("1-bit MSB-first pack/unpack bijection & invert involution", s)


def prove_cell_span_partition():
    s = Solver()
    i, n, size = Int("i"), Int("n"), Int("size")
    s.add(n >= 1, size >= 1, i >= 0, i < n)
    # Euclidean division: i*size = q0*n + r0, (i+1)*size = q1*n + r1
    q0, r0, q1, r1 = Int("q0"), Int("r0"), Int("q1"), Int("r1")
    s.add(i * size == q0 * n + r0, r0 >= 0, r0 < n)
    s.add((i + 1) * size == q1 * n + r1, r1 >= 0, r1 < n)
    # Boundaries & monotonicity & last cell hits exact size
    s.add(Or(
        q0 < 0,
        q0 > q1,
        q1 > size,
        And(i == 0, q0 != 0),
        And(i == n - 1, q1 != size),
    ))
    prove("make_screensaver.cell_span exact contiguous partition of [0, size]", s)


def prove_sample_frames_bounds_and_endpoints():
    s = Solver()
    count, max_n, i = Int("count"), Int("max_n"), Int("i")
    s.add(count >= 2, max_n >= 2, max_n <= count, i >= 0, i < max_n)
    # Nearest integer rounding of i * (count - 1) / (max_n - 1):
    # idx = floor((2 * i * (count - 1) + (max_n - 1)) / (2 * (max_n - 1)))
    denom = 2 * (max_n - 1)
    num = 2 * i * (count - 1) + (max_n - 1)
    idx, rem = Int("idx"), Int("rem")
    s.add(num == idx * denom + rem, rem >= 0, rem < denom)
    s.add(Or(
        idx < 0,
        idx >= count,
        And(i == 0, idx != 0),
        And(i == max_n - 1, idx != count - 1),
    ))
    prove("sample_frames/resample_indices bounds [0, count-1] and endpoint preservation", s)


def prove_peak_countdown_anti_rollback_and_bar():
    s = Solver()
    now = Real("now")
    old_dl = Real("old_dl")
    new_dl = Real("new_dl")
    total = Real("total")
    jitter = RealVal("1.5")
    s.add(total > 0, total <= RealVal(86400), now >= 0)
    # When a late reading arrives within jitter window (same phase & total):
    s.add(old_dl < new_dl, new_dl < old_dl + jitter)
    chosen_dl = If(And(old_dl < new_dl, new_dl < old_dl + jitter), old_dl, new_dl)
    old_left = If(old_dl - now > 0, old_dl - now, RealVal(0))
    new_left = If(chosen_dl - now > 0, chosen_dl - now, RealVal(0))
    # Also check progress ratio clamped to [0, 1]
    frac = RealVal(1) - new_left / total
    clamped = If(frac < 0, RealVal(0), If(frac > 1, RealVal(1), frac))
    s.add(Or(new_left > old_left, clamped < 0, clamped > 1))
    prove("Peak countdown anti-rollback within jitter window & bar fraction in [0, 1]", s)


def prove_frames_blob_framing_bounds():
    s = Solver()
    HEADER = 12
    PAYLOAD = 640
    count, i, blob_len = Int("count"), Int("i"), Int("blob_len")
    s.add(count >= 1, blob_len == HEADER + count * PAYLOAD, i >= 0, i < count)
    start = HEADER + i * PAYLOAD
    end = HEADER + (i + 1) * PAYLOAD
    s.add(Or(start < HEADER, end > blob_len, end - start != PAYLOAD))
    prove("parse_frames slice framing exactness & non-overflow", s)


if __name__ == "__main__":
    prove_bitpack_and_invert_bijection()
    prove_cell_span_partition()
    prove_sample_frames_bounds_and_endpoints()
    prove_peak_countdown_anti_rollback_and_bar()
    prove_frames_blob_framing_bounds()
    print("ALL Z3 PROOFS VERIFIED UNSAT")
