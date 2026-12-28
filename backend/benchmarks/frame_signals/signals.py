"""Per-frame signals from raw 320x180 gray frames on stdin, one CSV line per frame. `rust/` computes the same integers."""
import sys

import numpy as np

W, H, R, CELL = 320, 180, 16, 20


def shift(a, b):
    """Shift of profile a against b, both sums along one axis, within R samples; the smallest one wins a tie."""
    middle = a[R:-R]
    costs = [(int(np.abs(middle - b[R - d:len(b) - R - d]).sum()), abs(d), d) for d in range(-R, R + 1)]
    return min(costs)[2]


def main():
    before = None
    while len(data := sys.stdin.buffer.read(W * H)) == W * H:
        now = np.frombuffer(data, np.uint8).reshape(H, W).astype(np.int32)
        lap = 4 * now[1:-1, 1:-1] - now[:-2, 1:-1] - now[2:, 1:-1] - now[1:-1, :-2] - now[1:-1, 2:]
        cols, rows = now.sum(0), now.sum(1)
        out = [int(now.sum()), int((now <= 16).sum()), int((now >= 235).sum()), int(lap.sum()), int((lap * lap).sum(dtype=np.int64))]
        if before is not None:
            old, old_cols, old_rows = before
            dx, dy = shift(cols, old_cols), shift(rows, old_rows)
            rest = np.zeros((H, W), np.int32)  # what is left after the camera motion; zero where the old frame has no pixel
            y0, y1, x0, x1 = max(0, dy), H + min(0, dy), max(0, dx), W + min(0, dx)
            rest[y0:y1, x0:x1] = np.abs(now[y0:y1, x0:x1] - old[y0 - dy:y1 - dy, x0 - dx:x1 - dx])
            cells = rest.reshape(H // CELL, CELL, W // CELL, CELL).sum((1, 3))
            out += [int(np.abs(now - old).sum()), dx, dy, int(cells.sum()), int(cells.max())]
        before = now, cols, rows
        print(*out, sep=",")


main()
