"""Fine-tune the two ME3 policies from copied native-observer traces."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import tempfile
import numpy as np

from model import ACTIONS, BASE_SHA256, PARAMETERS, base_weights, fine_tune, forward, tokens
from records import SCHEMA, collect

def class_counts(role, rows):
    counts = Counter(r.label for r in rows)
    return {name: counts[name] for name in ACTIONS[role]}

def outcome_counts(role, rows):
    by_class = {}
    for name in ACTIONS[role]:
        by_class[name] = dict(sorted(Counter(r.outcome for r in rows if r.label == name).items()))
    return by_class

def split_sessions(rows, seed, groups=None):
    groups = groups or {}
    def group(row):
        return groups.get(row.session, row.session)
    sessions = {group(r) for r in rows}
    if len(sessions) < 2:
        return rows, []
    def split_key(session):
        return hashlib.sha256(f"{seed}:{session}".encode("utf8")).digest()
    held = set(sorted(sessions, key=split_key)[:max(1, (len(sessions) + 3) // 4)])
    return [r for r in rows if group(r) not in held], [r for r in rows if group(r) in held]

def evaluate(role, rows, model, groups=None):
    groups = groups or {}
    predictions = []
    for i in range(0, len(rows), 512):
        x = tokens(role, np.array([row.features for row in rows[i:i+512]]))
        probabilities, _ = forward(x, model)
        predictions.extend(ACTIONS[role][idx] for idx in probabilities.argmax(axis=1))
    def summary(pairs):
        by_class = {}
        for label in ACTIONS[role]:
            selected = [p for actual, p in pairs if actual == label]
            correct = sum(p == label for p in selected)
            by_class[label] = {"rows": len(selected), "correct": correct,
                               "recall": correct / len(selected) if selected else None}
        recalls = [cell["recall"] for cell in by_class.values() if cell["rows"]]
        return {"rows": len(pairs), "accuracy": sum(a == p for a, p in pairs)/len(pairs),
                "balanced_accuracy_present_classes": sum(recalls)/len(recalls), "by_class": by_class}
    together = list(zip(rows, predictions))
    per_session = {s: summary([(r.label, p) for r, p in together if groups.get(r.session, r.session) == s])
                   for s in sorted({groups.get(r.session, r.session) for r in rows})}
    agg = summary([(r.label, p) for r, p in together])
    agg["sessions"] = per_session
    agg["mean_session_balanced_accuracy"] = sum(
        item["balanced_accuracy_present_classes"] for item in per_session.values()) / len(per_session)
    return agg

def dump(path, data, *, compact=False):
    encoded = json.dumps(data, separators=(",", ":") if compact else None,
                         indent=None if compact else 2, allow_nan=False).encode("utf8")
    path.write_bytes(encoded + (b"" if compact else b"\n"))
    return hashlib.sha256(path.read_bytes()).hexdigest()

def fit_role(role, rows, out, opts, groups):
    train, held = split_sessions(rows, opts.seed, groups)
    result = {"role": role, "baseline_sha256": BASE_SHA256[role], "parameters": PARAMETERS[role],
              "class_order": ACTIONS[role], "class_counts": class_counts(role, rows),
              "confirmed_outcomes": outcome_counts(role, rows), "rows":len(rows),
              "train_rows":len(train), "held_out_rows":len(held),
              "training_sessions":sorted({r.session for r in train}),
              "held_out_sessions":sorted({r.session for r in held}), "promoted":False,
              "training_groups":sorted({groups.get(r.session,r.session) for r in train}),
              "held_out_groups":sorted({groups.get(r.session,r.session) for r in held}),
              "train_class_counts":class_counts(role, train), "held_out_class_counts":class_counts(role, held)}
    baseline = base_weights(role)
    if not train:
        result.update(status="no_native_data", candidate=None, evaluation=None, updates=0)
        return result
    weights, steps = fine_tune(role, train, opts.seed, opts.epochs, opts.learning_rate)
    if not all(np.isfinite(v).all() for v in weights.values()):
        raise ValueError(f"{role} candidate produced non-finite weights")
    filename = f"{role}-candidate.json"
    digest = dump(out / filename, {k:v.tolist() for k,v in weights.items()}, compact=True)
    result.update(candidate={"filename":filename, "sha256":digest}, updates=steps,
                  status="evaluated_candidate" if held else "provisional_single_session")
    result["evaluation"] = None
    if held:
        metrics = {"frozen_baseline":evaluate(role, held, baseline, groups), "native_candidate":evaluate(role, held, weights, groups)}
        # Competition rank preserves exact ties. Order within a tie has no significance.
        scores = {model: m["mean_session_balanced_accuracy"] for model,m in metrics.items()}
        ranking = [{"model":model, "index_0_to_100":100*score,
                    "rank":1+sum(s>score for s in scores.values())}
                   for model,score in sorted(scores.items(), key=lambda item:-item[1])]
        result["evaluation"]={"method":"argmax, mean of held-out-session balanced accuracies over present labels",
                              "ranking":ranking, "models":metrics}
    return result

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace", action="append", default=[], type=Path,
                        help="A verified copy of an original ME3 native observer TSV. Repeat for independent sessions.")
    parser.add_argument("--out", required=True, type=Path, help="Unused output directory, published after success.")
    parser.add_argument("--session-groups", type=Path,
                        help="JSON mapping of every accepted observer session ID to its verified game match ID.")
    parser.add_argument("--epochs", default=12, type=int)
    parser.add_argument("--learning-rate", default=0.0003, type=float)
    parser.add_argument("--seed", default=62036, type=int)
    opts=parser.parse_args()
    if opts.epochs < 1 or opts.seed < 0 or not (np.isfinite(opts.learning_rate) and opts.learning_rate>0):
        parser.error("epochs and learning rate must be positive and seed nonnegative")
    dest=opts.out.resolve()
    if dest.exists():
        parser.error("output already exists; use a new run directory to preserve previous evidence")
    dest.parent.mkdir(parents=True, exist_ok=True)
    rows, sources, rejected=collect(opts.trace)
    groups = {}
    group_sha256 = None
    if opts.session_groups:
        raw = opts.session_groups.read_bytes()
        groups = json.loads(raw)
        group_sha256 = hashlib.sha256(raw).hexdigest()
        if not isinstance(groups, dict) or not all(isinstance(v, str) and v.strip() for v in groups.values()):
            parser.error("session groups must map IDs to nonempty match names")
        if not {r.session for r in rows}.issubset(groups):
            parser.error("session grouping is missing one or more accepted observer sessions")
    with tempfile.TemporaryDirectory(prefix=".teacher-", dir=dest.parent) as tmp:
        stage=Path(tmp)/"run"
        stage.mkdir()
        roles={role:fit_role(role,[r for r in rows if r.role == role],stage,opts,groups) for role in ("ally","enemy")}
        source_sha={name:hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()
                    for name in ("train.py","records.py","model.py")}
        receipt={"schema":SCHEMA, "source_files":sources, "accepted_unique_decisions":len(rows),
                 "rejected":rejected, "seed":opts.seed, "epochs":opts.epochs, "learning_rate":opts.learning_rate,
                 "source_sha256":source_sha, "numpy_version":np.__version__, "roles":roles,
                 "session_groups_sha256":group_sha256,
                 "evaluation_unit":"verified game match" if groups else "observer session"}
        dump(stage/"training-receipt.json",receipt)
        # The empty destination is never created until the run and receipt are complete.
        os.rename(stage,dest)
    print(json.dumps({role:{"rows":r["rows"],"status":r["status"]} for role,r in roles.items()}))

if __name__=="__main__":
    main()
