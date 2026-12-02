"""NumPy forward and backward pass shared by both original ME3 policies."""
from pathlib import Path
import hashlib
import json
import numpy as np

BASE = Path(__file__).resolve().parent / "base"
BASE_SHA256 = {
    "ally": "1fa8295b3458648c9c094302f8b18890d642588d14f881a2924b87cc4c3ed448",
    "enemy": "4e8701901ef3f129f67b9cbbd594b596bc5860019a0a63151dd19f2cbc32eeb5",
}
ACTIONS = {"ally": ("hold", "follow", "revive", "objective", "regroup"),
           "enemy": ("native", "advance")}
SLOTS = {"ally": ((0, 1), (2, 3), (4,), (5, 6), (7,)),
         "enemy": ((0,), (1,), (2,), (3,))}
PARAMETERS = {"ally": 3509, "enemy": 398}

def base_weights(role):
    raw = (BASE / (role + ".json")).read_bytes()
    if hashlib.sha256(raw).hexdigest() != BASE_SHA256[role]:
        raise ValueError(f"{role} original weight digest changed")
    model = {k: np.asarray(v, dtype=np.float64) for k, v in json.loads(raw).items()}
    if sum(v.size for v in model.values()) != PARAMETERS[role]:
        raise ValueError(f"{role} weight count changed")
    return model

def tokens(role, values):
    slots = SLOTS[role]
    count, channels = values.shape
    positions = len(slots) + 1
    x = np.zeros((count, positions, channels + positions))
    for pos, columns in enumerate(slots):
        x[:, pos, list(columns)] = values[:, list(columns)]
    x[:, :, channels:] = np.eye(positions)
    return x

def softmax(value):
    exp = np.exp(value - value.max(axis=-1, keepdims=True))
    return exp / exp.sum(axis=-1, keepdims=True)

def forward(x, p):
    h = x @ p["E"]
    q = h[:, -1] @ p["Q"]
    k, v = h @ p["K"], h @ p["V"]
    a = softmax(np.einsum("bd,btd->bt", q, k) / np.sqrt(k.shape[-1]))
    z = h[:, -1] + np.einsum("bt,btd->bd", a, v)
    g = np.tanh(z @ p["U"] + p["b"])
    return softmax(g @ p["P"] + p["c"]), (h, q, k, v, a, z, g)

def gradients(x, y, p):
    prob, (h, q, k, v, a, z, g) = forward(x, p)
    prob[np.arange(len(y)), y] -= 1
    prob /= len(y)
    dg = (prob @ p["P"].T) * (1 - g*g)
    dz = dg @ p["U"].T
    da = np.einsum("bd,btd->bt", dz, v)
    dv = a[:, :, None] * dz[:, None, :]
    ds = a * (da - (da*a).sum(axis=1, keepdims=True)) / np.sqrt(k.shape[-1])
    dq = np.einsum("bt,btd->bd", ds, k)
    dk = ds[:, :, None] * q[:, None, :]
    dh = dv @ p["V"].T + dk @ p["K"].T
    dh[:, -1] += dz + dq @ p["Q"].T
    def merge(a):
        return a.reshape(-1, a.shape[-1])
    return {"P": g.T @ prob, "c": prob.sum(0), "U": z.T @ dg, "b": dg.sum(0),
            "Q": h[:, -1].T @ dq, "K": merge(h).T @ merge(dk),
            "V": merge(h).T @ merge(dv), "E": merge(x).T @ merge(dh)}

def fine_tune(role, rows, seed, epochs, learning_rate):
    # Load a fresh copy. The checked-in baseline is never rewritten.
    p = base_weights(role)
    x = tokens(role, np.asarray([row.features for row in rows]))
    y = np.asarray([ACTIONS[role].index(row.label) for row in rows])
    first = {k: np.zeros_like(v) for k, v in p.items()}
    second = {k: np.zeros_like(v) for k, v in p.items()}
    rng = np.random.default_rng(seed)
    step = 0
    for _ in range(epochs):
        order = rng.permutation(len(rows))
        for start in range(0, len(rows), 64):
            batch = order[start:start+64]
            step += 1
            for key, grad in gradients(x[batch], y[batch], p).items():
                first[key] = 0.9*first[key] + 0.1*grad
                second[key] = 0.999*second[key] + 0.001*grad*grad
                mv = first[key] / (1 - 0.9**step)
                vv = second[key] / (1 - 0.999**step)
                p[key] -= learning_rate * mv / (np.sqrt(vv) + 1e-8)
    return p, step
