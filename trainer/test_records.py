"""Artificial protocol fixtures exercise validation only. They never create model weights."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import numpy as np

from records import collect, FIELDS, validate, Invalid
from train import evaluate, split_sessions
from model import base_weights, PARAMETERS

def fixture_row(**changes):
    controller = "MPMap.PersistentLevel.SFXAI_Trooper_8"
    host = "MPMap.PersistentLevel.SFXPawn_PlayerSoldier_1"
    values = dict(schema="sg-native-teacher-v1", session="2026-12-02:MPMap.PersistentLevel.SGNativeTeacherObserver_7:SGNativeTeacher.tsv",
                  seq="1", actor="MPMap.PersistentLevel.SFXPawn_Trooper_19", controller=controller,
                  role="enemy", source="stock_ai", pre_t="20.00", cmd_t="20.25", result_t="21.25",
                  previous_cmd="None", cmd_instance=controller+".SFXAICmd_MoveToGoal_2",
                  cmd_class="SFXAICmd_MoveToGoal", goal=host, host=host, features="1500,1,0.67,0",
                  label="advance", outcome="moved_toward_host", displacement_uu="40", approach_uu="32", fired="0")
    values.update(changes)
    return [values[f] for f in FIELDS]

def serialize(cells):
    return "\t".join(FIELDS)+"\n"+"".join("\t".join(row)+"\n" for row in cells)

class ProtocolTests(unittest.TestCase):
    def test_synthetic_unit_example_shows_distance_conversion(self):
        self.assertEqual(validate(fixture_row()).features[0], .5)

    def test_no_data(self):
        rows, files, errors = collect([])
        self.assertEqual((rows,files,errors),([],[],{}))
        for role, count in PARAMETERS.items():
            self.assertEqual(sum(v.size for v in base_weights(role).values()), count)

    def test_duplicates_conflicts_and_fixture_snapshot(self):
        with tempfile.TemporaryDirectory() as tmp:
            realname = Path(tmp)/"SGNativeTeacher.tsv"
            fake = Path(tmp)/"fixture.tsv"
            copy = Path(tmp)/"SGNativeTeacher-copy.tsv"
            payload = serialize([fixture_row()])
            copy.write_text(payload)
            realname.write_text(payload)
            fake.write_text(payload)
            rows, _, rejected = collect([realname, fake, copy])
            self.assertEqual(len(rows), 1)
            self.assertEqual(rejected, {"duplicate_command_instance":1, "fixture_or_synthetic_path":1})
            copy.write_text(serialize([fixture_row(result_t="21.5")]))
            rows, _, rejected = collect([realname, copy])
            self.assertEqual(len(rows),0)
            self.assertEqual(rejected["conflicting_record"],2)

    def test_close_matches_count_sequence_and_world_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"SGNativeTeacher.tsv"
            body = serialize([fixture_row()])
            path.write_text(body+"#closed\t1\t22.0\n")
            rows, files, _ = collect([path])
            self.assertEqual((len(rows), files[0]["capture_state"]), (1, "closed_count_verified"))
            for suffix in ("#closed\t2\t22.0\n", "#closed\t1\t20.0\n", "#closed\t1\t22.0\nextra\n"):
                path.write_text(body + suffix)
                rows, files, rejected = collect([path])
                self.assertFalse(rows)
                self.assertTrue(rejected)
            path.write_text(serialize([fixture_row(seq="2")])+"#closed\t1\t22.0\n")
            self.assertFalse(collect([path])[0])

    def test_partial_utf16_snapshot(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"SGNativeTeacher.tsv"
            data = serialize([fixture_row()]).encode("utf-16")
            path.write_bytes(data + "truncated".encode("utf-16-le")[:-1])
            rows, files, _ = collect([path])
            self.assertEqual(len(rows),1)
            self.assertTrue(files[0]["incomplete_final_line"])

    def test_missing_wrong_owner_and_insufficient_outcome(self):
        for updates in (
            {"actor":""}, {"cmd_t":"21.0"}, {"features":"3001,1,0.5,0"},
            {"controller":"MPMap.PlayerController_1"}, {"controller":"MPMap.SFXAI_Trooper_0"},
            {"source":"synthetic"}, {"label":"revive"}, {"previous_cmd":fixture_row()[FIELDS.index("cmd_instance")]},
            {"approach_uu":"45"}, {"goal":"Other"}, {"displacement_uu":"12","approach_uu":"5"},
            {"pre_t":"NaN"}, {"features":"1500,0,0.8,0.3"}, {"seq":"0"},
        ):
            with self.subTest(updates=updates), self.assertRaises(Invalid):
                validate(fixture_row(**updates))

    def test_hold_and_follow_validation_for_allies(self):
        host=fixture_row()[FIELDS.index("host")]
        ai="MPMap.PersistentLevel.SFXAI_AutoBot_2"
        base=dict(controller=ai, actor="MPMap.PersistentLevel.SFXPawn_Soldier_5", role="ally", features="0,0.3,0,1,0.3,0.2,1,1")
        fire=dict(cmd_class="SFXAICmd_FireWeapon",cmd_instance=ai+".SFXAICmd_FireWeapon_3",label="hold",
                  fired="1",outcome="fired_in_place",displacement_uu="5",approach_uu="0")
        self.assertEqual(validate(fixture_row(**base,**fire)).label,"hold")
        self.assertEqual(validate(fixture_row(**base,label="follow",goal=host,cmd_instance=ai+".SFXAICmd_MoveToGoal_3")).label,"follow")

    def test_held_out_sessions_do_not_cross(self):
        rows = [validate(fixture_row(session=f"{i}:MPMap.SGNativeTeacherObserver_{i}:SGNativeTeacher-{i}.tsv"))
                for i in range(5)]
        train, held = split_sessions(rows,42)
        self.assertTrue(train and held)
        self.assertTrue({r.session for r in train}.isdisjoint(r.session for r in held))
        self.assertEqual(split_sessions(rows[:1],42)[1], [])
        same_game={row.session:"same verified match" for row in rows}
        self.assertEqual(split_sessions(rows,42,same_game)[1], [])

    def test_per_session_balanced_accuracy(self):
        # Scores are predetermined predictions for an arithmetic test only.
        from dataclasses import replace
        r=validate(fixture_row())
        rows=[replace(r, label="native", session="s1"), replace(r, label="native", session="s1"),
              replace(r, label="advance", session="s1"), replace(r, label="advance", session="s2")]
        probabilities=np.array([[1,0],[0,1],[0,1],[1,0]])
        with patch("train.forward", return_value=(probabilities,None)):
            stats=evaluate("enemy",rows,{})
        self.assertAlmostEqual(stats["sessions"]["s1"]["balanced_accuracy_present_classes"],.75)
        self.assertEqual(stats["sessions"]["s2"]["by_class"]["native"]["recall"],None)
        self.assertAlmostEqual(stats["mean_session_balanced_accuracy"],.375)

if __name__=="__main__":
    unittest.main()
