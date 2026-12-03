"""Artificial protocol fixtures only; none are admitted as training data."""
from pathlib import Path
import tempfile
import unittest
from records import FIELDS, FIELDS_V2, SCHEMA, SCHEMA_V2, Invalid, collect, validate


def row_v2(pawn="SFXPawn_GethTrooper", brain="SFXAI_GethTrooper", **changes):
    controller = "MPMap.PersistentLevel." + brain + "_8"
    host = "MPMap.PersistentLevel.SFXPawn_PlayerSoldier_1"
    values = dict(schema=SCHEMA_V2,
        session="2026-12-03:MPMap.PersistentLevel.SGNativeTeacherObserver_7:SGNativeTeacher.tsv",
        seq="1", actor="MPMap.PersistentLevel." + pawn + "_19", controller=controller,
        role="enemy", source="stock_ai", pre_t="20", cmd_t="20.25", result_t="21.25",
        previous_cmd="None", cmd_instance=controller+".SFXAICmd_MoveToGoal_2",
        cmd_class="SFXAICmd_MoveToGoal", goal=host, host=host,
        features="1500,1,0.67,0", label="advance", outcome="moved_toward_host",
        displacement_uu="40", approach_uu="32", fired="0",
        pawn_class="SFXGameContent."+pawn, controller_class="SFXGameContent."+brain,
        horde_wave="MPMap.PersistentLevel.SFXWave_Horde_2",
        stock_enemy_type="native_type", stock_archetype="Char_Enemies.Archetypes.Native",
        native_clean="1", wave_member="1")
    values.update(changes)
    return [values[key] for key in FIELDS_V2]


def serialise(header, rows):
    return "\t".join(header)+"\n"+"".join("\t".join(row)+"\n" for row in rows)


class AllFactionRecordsTests(unittest.TestCase):
    def test_roster_provenance_accepts_distinct_native_classes(self):
        # Representative protocol identities; this is not proof of game-class support.
        for pawn, brain in (("SFXPawn_Trooper", "SFXAI_Trooper"),
                            ("SFXPawn_GethTrooper", "SFXAI_GethTrooper"),
                            ("SFXPawn_Husk", "SFXAI_Husk"),
                            ("SFXPawn_Collector", "SFXAI_Collector")):
            with self.subTest(pawn=pawn):
                row = validate(row_v2(pawn, brain))
                self.assertTrue(row.pawn_class.endswith(pawn))
                self.assertTrue(row.controller_class.endswith(brain))
                self.assertEqual(row.features[0], .5)
                self.assertEqual(row.horde_wave, "MPMap.PersistentLevel.SFXWave_Horde_2")

    def test_membership_and_cleanliness_are_required(self):
        for change in (dict(wave_member="0"), dict(native_clean="0"),
                       dict(horde_wave="None"), dict(stock_enemy_type="None"),
                       dict(stock_archetype=""), dict(controller_class="SFXGame.SFXAI_Trooper"),
                       dict(pawn_class="SFXGame.SFXPawn_Trooper")):
            with self.subTest(change=change), self.assertRaises(Invalid):
                validate(row_v2(**change))

    def test_model_and_human_outcomes_remain_excluded(self):
        for change in (dict(source="transformer"), dict(source="counts"),
                       dict(cmd_class="SGEnemyBoundedAdvance"),
                       dict(previous_cmd="MPMap.SGEnemyBoundedAdvance_3"),
                       dict(actor="MPMap.PersistentLevel.SFXPawn_PlayerSoldier_1"),
                       dict(controller="MPMap.PersistentLevel.PlayerController_0"),
                       dict(stock_archetype="SGEnemyControlledPrototype")):
            with self.subTest(change=change), self.assertRaises(Invalid):
                validate(row_v2(**change))
        with self.assertRaises(Invalid):
            validate(row_v2("SFXPawn_PlayerSoldier", "SFXAI_Trooper"))
        with self.assertRaises(Invalid):
            validate(row_v2("SFXPawn_Soldier", "SFXAI_AutoBot"))

    def test_new_classes_cannot_be_smuggled_into_legacy_schema(self):
        row = row_v2()[:len(FIELDS)]
        row[0] = SCHEMA
        with self.assertRaises(Invalid):
            validate(row)
        old = row_v2("SFXPawn_Trooper", "SFXAI_Trooper")[:len(FIELDS)]
        old[0] = SCHEMA
        self.assertEqual(validate(old).role, "enemy")

    def test_special_animation_is_observed_without_invented_label(self):
        controller = "MPMap.PersistentLevel.SFXAI_GethTrooper_8"
        for change in (dict(cmd_class="SFXAICmd_SpecialPower",
                            cmd_instance=controller+".SFXAICmd_SpecialPower_2"),
                       dict(label="unlabeled")):
            with self.subTest(change=change), self.assertRaises(Invalid):
                validate(row_v2(**change))

    def test_v2_ally_and_legacy_capture_headers_coexist(self):
        ally = row_v2("SFXPawn_Soldier", "SFXAI_AutoBot", role="ally",
            features="0,.3,0,1,.3,.2,1,1", label="follow",
            horde_wave="None", stock_enemy_type="None", stock_archetype="None",
            wave_member="0")
        self.assertEqual(validate(ally).label, "follow")
        with tempfile.TemporaryDirectory() as tmp:
            p1, p2 = Path(tmp)/"SGNativeTeacher-old.tsv", Path(tmp)/"SGNativeTeacher-new.tsv"
            old = row_v2("SFXPawn_Trooper", "SFXAI_Trooper")[:len(FIELDS)]
            old[0] = SCHEMA
            old[1] = old[1].replace("Observer_7", "Observer_6")
            p1.write_text(serialise(FIELDS, [old])+"#closed\t1\t22\n")
            p2.write_text(serialise(FIELDS_V2, [row_v2()])+"#closed\t1\t22\n")
            rows, files, rejected = collect([p1, p2])
            self.assertEqual(len(rows), 2)
            self.assertFalse(rejected)
            self.assertEqual([f["capture_state"] for f in files],
                             ["closed_count_verified", "closed_count_verified"])

    def test_header_schema_mismatch_and_bad_command_owner_rejected(self):
        bad = row_v2(cmd_instance="MPMap.OtherAI_2.SFXAICmd_MoveToGoal_2")
        with self.assertRaises(Invalid):
            validate(bad)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)/"SGNativeTeacher.tsv"
            mismatch = row_v2()
            mismatch[0] = SCHEMA
            p.write_text(serialise(FIELDS_V2, [mismatch]))
            rows, _, rejected = collect([p])
            self.assertFalse(rows)
            self.assertEqual(rejected, {"row_header_schema_mismatch":1})




class UnrealProducerContractTests(unittest.TestCase):
    def test_unreal_header_exactly_matches_ingestion_schema(self):
        import json
        import re
        source = (Path(__file__).resolve().parents[1]/"Classes"/"SGNativeTeacherObserver.uc").read_text()
        expression = source.split('Writer.Logf("schema"', 1)[1].split(");", 1)[0]
        tokens = re.findall(r'"[^"]*"|Separator', '"schema"' + expression)
        header = "".join("\t" if token == "Separator" else json.loads(token) for token in tokens)
        self.assertEqual(header.split("\t"), FIELDS_V2)


if __name__ == "__main__":
    unittest.main()
