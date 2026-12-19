"""Generate single-strip RGGB DNGs in a new disposable fixture directory."""
from pathlib import Path
import sys

import numpy as np
import tifffile


def write(folder, name, raw, black=64):
    tags = [
        (254, 4, 1, 0), (271, 2, 0, "Synthetic Test Camera"), (272, 2, 0, "RGGB 1536x1024"),
        (33421, 3, 2, (2, 2)), (33422, 1, 4, bytes([0, 1, 1, 2])),
        (50706, 1, 4, bytes([1, 4, 0, 0])), (50707, 1, 4, bytes([1, 1, 0, 0])),
        (50708, 2, 0, "Synthetic Test Camera RGGB"), (50713, 3, 2, (1, 1)),
        (50714, 4, 1, black), (50717, 4, 1, 65535),
        (50721, 10, 9, (1, 1, 0, 1, 0, 1, 0, 1, 1, 1, 0, 1, 0, 1, 0, 1, 1, 1)),
        (50728, 5, 3, (1, 1, 1, 1, 1, 1)), (50778, 3, 1, 21),
    ]
    plane = raw.astype("<u2")
    tifffile.imwrite(folder / (name + ".dng"), plane, photometric=32803, metadata=None,
                     rowsperstrip=1024, extratags=[(*t, False) for t in tags])
    plane.tofile(folder / (name + ".plane"))
    (folder / (name + ".black")).write_text(str(black))


def main(folder):
    folder.mkdir()
    y, x = np.ogrid[:1024, :1536]
    flat = np.full((1024, 1536), 24064)
    write(folder, "flat", flat)
    write(folder, "low-black", flat, 2040)
    write(folder, "high-black", flat, 8188)
    distance = (x % 256 - 128) ** 2 + (y % 256 - 128) ** 2
    radius = 1 << (x // 256)
    depth = (y // 256 + 1) * 0.1
    write(folder, "matrix", 64 + np.rint(24000 * (1 - depth * np.exp(-0.5 * distance / radius ** 2))))
    center = (x - 768) ** 2 + (y - 512) ** 2
    checker = np.where((x // 4 + y // 4) % 2, 100, -100)
    write(folder, "severe", 64 + checker + np.rint(24000 * (1 - 0.8 * np.exp(-0.5 * center / 256))))
    write(folder, "hard", np.where(center < 256, 16864, 24064))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
