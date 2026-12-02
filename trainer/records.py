"""Validate and deduplicate the causal rows written by the ME3 native AI observer."""
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
import hashlib
import math
import re

FIELDS = ("schema session seq actor controller role source pre_t cmd_t result_t previous_cmd "
          "cmd_instance cmd_class goal host features label outcome displacement_uu approach_uu fired").split()
SCHEMA = "sg-native-teacher-v1"
FIRE = "SFXAICmd_FireWeapon"
MOVE = "SFXAICmd_MoveToGoal"
MELEE = "SFXAICmd_MoveToMeleeRange"
FORBIDDEN = re.compile(r"synthetic|fixture|mock|fabricated|transformer|sgindependent|sgenemy|sgme3squad", re.I)

@dataclass(frozen=True)
class Row:
    session: str
    seq: int
    actor: str
    cmd_instance: str
    role: str
    features: tuple
    label: str
    outcome: str
    pre_t: float
    cmd_t: float
    result_t: float
    payload: tuple

class Invalid(ValueError):
    pass

def number(value):
    try:
        n = float(value)
    except (ValueError, OverflowError):
        raise Invalid("invalid_number") from None
    if not math.isfinite(n):
        raise Invalid("nonfinite_number")
    return n

def stock_instance(path, cls):
    name = re.split(r"[.:]", path)[-1]
    return bool(re.fullmatch(re.escape(cls) + r"(?:_\d+)?", name))

def flag(value):
    if value not in {"0", "1"}:
        raise Invalid("invalid_fired_flag")
    return value == "1"

def identity(value):
    return bool(value.strip()) and value.strip().lower() not in {"-", "none", "null", "unknown"}

def validate(cells):
    if len(cells) != len(FIELDS):
        raise Invalid("field_count")
    d = dict(zip(FIELDS, cells))
    if d["schema"] != SCHEMA or d["source"] != "stock_ai":
        raise Invalid("source_or_schema")
    if FORBIDDEN.search(" ".join((d["actor"], d["controller"], d["source"], d["session"],
                                  d["cmd_instance"], d["cmd_class"], d["previous_cmd"]))):
        raise Invalid("non_native_origin")
    if not all(identity(d[key]) for key in ("session", "actor", "controller", "cmd_instance", "cmd_class", "host")):
        raise Invalid("missing_identity")
    if (d["actor"].casefold() == d["host"].casefold() or
        re.search(r"playercontroller|playerinput", d["controller"], re.I)):
        raise Invalid("human_actor")
    if "SGNativeTeacherObserver" not in d["session"] or "SGNativeTeacher" not in d["session"].rsplit(":", 1)[-1]:
        raise Invalid("unrecognized_native_session")
    if not d["seq"].isdigit() or not 1 <= int(d["seq"]) <= 4096:
        raise Invalid("invalid_seq")
    if d["previous_cmd"].casefold() == d["cmd_instance"].casefold():
        raise Invalid("no_new_command")
    pre, cmd, result = (number(d[key]) for key in ("pre_t", "cmd_t", "result_t"))
    if not (0 <= pre < cmd < result and cmd - pre <= 0.7501 and 0.7499 <= result - cmd <= 2.0001):
        raise Invalid("invalid_time_pair")
    feats = list(map(number, d["features"].split(",")))
    role = d["role"]
    if role not in {"enemy", "ally"} or len(feats) != (4 if role == "enemy" else 8):
        raise Invalid("role_or_feature_count")
    controller_class = "SFXAI_Trooper" if role == "enemy" else "SFXAI_AutoBot"
    if not stock_instance(d["controller"], controller_class):
        raise Invalid("ineligible_controller")
    if role == "enemy" and not stock_instance(d["actor"], "SFXPawn_Trooper"):
        raise Invalid("ineligible_enemy")
    cls = d["cmd_class"]
    command_owner = re.split(r"[.:]", d["cmd_instance"])
    if (not stock_instance(d["cmd_instance"], cls) or
        command_owner[:-1] != re.split(r"[.:]", d["controller"])):
        raise Invalid("command_owner_or_class_mismatch")
    if role == "enemy":
        if not 0 <= feats[0] <= 3000:
            raise Invalid("enemy_distance_uu")
        feats[0] /= 3000
    if not all(0 <= f <= 1 for f in feats):
        raise Invalid("feature_range")
    binary = (1, 3) if role == "enemy" else (0, 2, 7)
    if any(feats[i] not in (0, 1) for i in binary):
        raise Invalid("nonbinary_feature")
    if role == "ally" and feats[7] != 1:
        raise Invalid("inactive_wave")
    displacement = number(d["displacement_uu"])
    approach = number(d["approach_uu"])
    fired = flag(d["fired"])
    if displacement < 0 or abs(approach) > displacement + 0.001:
        raise Invalid("impossible_geometry")
    if d["label"] == "unlabeled":
        raise Invalid("observed_without_teaching_label")
    if cls == FIRE:
        expected = "hold" if role == "ally" else "native"
        if d["outcome"] != "fired_in_place" or not fired or displacement > 30:
            raise Invalid("unconfirmed_firing")
    elif cls == MOVE or (role == "enemy" and cls == MELEE):
        expected = "follow" if role == "ally" else "advance"
        if d["goal"].casefold() != d["host"].casefold() or d["outcome"] != "moved_toward_host":
            raise Invalid("wrong_move_goal_or_outcome")
        if displacement < 30 or approach < 20:
            raise Invalid("unconfirmed_movement")
    else:
        raise Invalid("unmapped_stock_command")
    if d["label"] != expected:
        raise Invalid("label_disagrees_with_command")
    return Row(d["session"], int(d["seq"]), d["actor"], d["cmd_instance"], role, tuple(feats),
               d["label"], d["outcome"], pre, cmd, result, tuple(cells))

def lines_from_snapshot(raw):
    # Unreal FileLog may use UTF-16LE. Decode completed lines only so a writer
    # interrupted in a code point or before its end-of-line cannot make a row.
    if raw.startswith(b"\xff\xfe") or (len(raw) > 2 and raw[1] == 0):
        data = raw.removeprefix(b"\xff\xfe")
        end = data[:len(data)//2*2].rfind(b"\n\x00")
        if end < 0 or end % 2:
            return [], bool(data)
        return data[:end+2].decode("utf-16-le").splitlines(), end+2 != len(data)
    if raw.startswith(b"\xfe\xff"):
        raise Invalid("unsupported_trace_encoding")
    end = raw.rfind(b"\n")
    if end < 0:
        return [], bool(raw)
    return raw[:end+1].decode("utf-8-sig").splitlines(), end+1 != len(raw)

def checked_body(lines, record):
    rows = [line.split("\t") for line in lines if line]
    footers = [i for i, fields in enumerate(rows) if fields[0].startswith("#closed")]
    record["capture_state"] = "open_snapshot"
    declared_count = None
    closed_at = None
    if footers:
        if footers != [len(rows)-1] or len(rows[-1]) != 3 or rows[-1][0] != "#closed":
            raise Invalid("malformed_close_record")
        _, count, time = rows.pop()
        if not count.isascii() or not count.isdigit() or len(count) > 4:
            raise Invalid("bad_close_count")
        declared_count = int(count)
        closed_at = number(time)
        if declared_count != len(rows) or closed_at < 0 or record["incomplete_final_line"]:
            raise Invalid("close_does_not_match_snapshot")
    if len(rows) > 4096:
        raise Invalid("observer_count_out_of_range")
    sessions = set()
    for index, fields in enumerate(rows, 1):
        if len(fields) != len(FIELDS) or fields[2] != str(index):
            raise Invalid("missing_or_reordered_capture_row")
        if declared_count is not None and number(fields[9]) > closed_at + 0.0001:
            raise Invalid("close_time_precedes_outcome")
        sessions.add(fields[1])
    if len(sessions) > 1:
        raise Invalid("mixed_observer_sessions_in_one_capture")
    record["observer_session"] = next(iter(sessions), None)
    record["complete_rows_in_snapshot"] = len(rows)
    if declared_count is not None:
        record.update(capture_state="closed_count_verified", closed_at=closed_at, declared_count=declared_count)
    return rows

def collect(paths):
    files, candidates, rejected = [], [], Counter()
    for path in sorted(map(Path, paths), key=str):
        raw = path.read_bytes()
        record = {"path": str(path), "bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}
        files.append(record)
        if FORBIDDEN.search(path.name) or any(part.lower() in {"fixtures", "fixture-replay", "synthetic", "tests"} for part in path.parts):
            record["rejected"] = "fixture_or_synthetic_path"
            rejected[record["rejected"]] += 1
            continue
        try:
            lines, partial = lines_from_snapshot(raw)
        except (UnicodeError, Invalid):
            record["rejected"] = "undecodable_trace"
            rejected[record["rejected"]] += 1
            continue
        record["incomplete_final_line"] = partial
        if not lines or lines[0].split("\t") != FIELDS:
            record["rejected"] = "missing_collector_header"
            rejected[record["rejected"]] += 1
            continue
        try:
            body = checked_body(lines[1:], record)
        except Invalid as err:
            record["rejected"] = str(err)
            rejected[str(err)] += 1
            continue
        for cells in body:
            try:
                candidates.append(validate(cells))
            except Invalid as err:
                rejected[str(err)] += 1

    # Identical copies of a capture cannot increase its effective sample size.
    # Conflicting incarnations of a command or sequence reject all copies.
    by_command, by_seq = defaultdict(set), defaultdict(set)
    for row in candidates:
        by_command[(row.session, row.actor, row.cmd_instance)].add(row.payload)
        by_seq[(row.session, row.seq)].add(row.payload)
    seen, accepted = set(), []
    for row in candidates:
        key = (row.session, row.actor, row.cmd_instance)
        if len(by_command[key]) > 1 or len(by_seq[(row.session, row.seq)]) > 1:
            rejected["conflicting_record"] += 1
        elif key in seen:
            rejected["duplicate_command_instance"] += 1
        else:
            accepted.append(row)
            seen.add(key)
    accepted.sort(key=lambda row: (row.session, row.seq, row.actor))
    return accepted, files, dict(sorted(rejected.items()))
