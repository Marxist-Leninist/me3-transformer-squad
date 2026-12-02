"""Fold paired original ME3 Transformer checkpoints into a data-only live profile."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile
import zlib

import numpy as np


SCHEMA = "me3-folded-profile-v1"
LAYOUT = {"ally": (14, 24, 48, 5, 3509), "enemy": (9, 8, 12, 2, 398)}
FOLDED_SHAPE = {"ally": [14, 672, 48, 240, 5], "enemy": [9, 108, 12, 24, 2]}


def distinct_keys(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f"duplicate checkpoint field {key}")
        result[key] = value
    return result


def pack_role(path, role, expected_digest=None):
    data = path.read_bytes()
    if len(data) > 1_000_000:
        raise ValueError(f"{role} checkpoint exceeds the size limit")
    digest = hashlib.sha256(data).hexdigest()
    if expected_digest is not None and digest != expected_digest.lower():
        raise ValueError(f"{role} source digest differs from expected checkpoint")
    rows, width, hidden, classes, expected_count = LAYOUT[role]
    shapes = {"E": (rows, width), "Q": (width, width), "K": (width, width),
              "V": (width, width), "U": (width, hidden), "b": (hidden,),
              "P": (hidden, classes), "c": (classes,)}
    raw = json.loads(data, object_pairs_hook=distinct_keys)
    if not isinstance(raw, dict) or set(raw) != set(shapes):
        raise ValueError(f"wrong {role} parameter names")
    p = {}
    for key, shape in shapes.items():
        items = np.asarray(raw[key], dtype=object)
        if items.shape != shape or any(type(x) not in (int, float) for x in items.flat):
            raise ValueError(f"invalid {role} tensor {key}")
        a = np.asarray(raw[key])
        if a.dtype.kind not in "fiu":
            raise ValueError(f"invalid {role} tensor {key}")
        a = a.astype(np.float64)
        if not np.isfinite(a).all():
            raise ValueError(f"nonfinite {role} tensor {key}")
        p[key] = a
    if sum(t.size for t in p.values()) != expected_count:
        raise ValueError(f"{role} parameter count changed")
    with np.errstate(over="raise", invalid="raise"):
        q = p["E"][-1] @ p["Q"]
        folded = [p["E"] @ p["K"] @ q / np.sqrt(width),
                  p["E"] @ p["V"] @ p["U"], p["E"][-1] @ p["U"] + p["b"],
                  p["P"], p["c"]]
    shape = [item.size for item in folded]
    if shape != FOLDED_SHAPE[role]:
        raise ValueError(f"{role} folded table lengths differ")
    floats = np.concatenate([item.ravel() for item in folded])
    if not np.isfinite(floats).all() or np.any(np.abs(floats) > 256):
        raise ValueError(f"{role} folded values exceed the input range")
    # The receiver accepts ordinary decimal strings. Keep the same float32
    # precision as the compiled default weights and normalize negative zero.
    values = []
    for f in floats.astype(np.float32):
        value = f"{f:.9f}".rstrip("0").rstrip(".")
        values.append("0" if value in ("-0", "") else value)
    wire = ",".join(values).encode("ascii")
    return {"source_sha256": digest, "parameters": expected_count, "shape": shape,
            "values": values, "folded_sha256": hashlib.sha256(wire).hexdigest(),
            "wire_adler32": f"{zlib.adler32(wire):08x}"}


def publish_new(path, profile):
    path = path.resolve()
    if not path.parent.is_dir():
        raise ValueError("output directory does not exist")
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
            tmp = Path(out.name)
            out.write((json.dumps(profile, separators=(",", ":"), allow_nan=False) + "\n").encode())
            out.flush()
            os.fsync(out.fileno())
        # Publish a complete file without replacing a concurrent publication.
        os.link(tmp, path)
    finally:
        if tmp is not None:
            tmp.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for role in LAYOUT:
        parser.add_argument("--" + role, type=Path, required=True)
        parser.add_argument("--expect-" + role, help="Optional expected SHA-256 of this raw checkpoint")
    parser.add_argument("--out", type=Path, required=True, help="Fresh profile destination")
    args = parser.parse_args()
    profile = {"schema": SCHEMA}
    for role in LAYOUT:
        profile[role] = pack_role(getattr(args, role), role, getattr(args, "expect_" + role))
    publish_new(args.out, profile)
    print(json.dumps({role: {key: profile[role][key] for key in ("source_sha256", "folded_sha256", "wire_adler32")}
                      for role in LAYOUT}, indent=2))


if __name__ == "__main__":
    main()
