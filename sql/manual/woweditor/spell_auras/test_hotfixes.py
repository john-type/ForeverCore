#!/usr/bin/env python3
"""Verify the three independent aura experiments in a disposable MariaDB."""

import argparse
from dataclasses import dataclass
from pathlib import Path
import re
import runpy


HERE = Path(__file__).resolve().parent
BRIARWOOD = HERE.parent / "briarwood_flame"
fixtures = runpy.run_path(str(BRIARWOOD / "test_hotfixes.py"))
BUILD = fixtures["BUILD"]
TABLE_HASHES = {**fixtures["TABLE_HASHES"], "spell_aura_options": 4096770149}
schema_from = fixtures["schema_from"]
source = fixtures["source"]
temporary_mariadb = fixtures["temporary_mariadb"]
FLAMEGUARD_HELPER = 950504


@dataclass(frozen=True)
class AuraSpell:
    folder: str
    spell: int
    record: int
    name: str
    school: int
    duration: int
    icon: int
    tooltip: str
    first_push: int
    first_unique: int
    effects: tuple[tuple[int, ...], ...]

    def script(self, action):
        return (HERE / self.folder / f"{action}_hotfixes.sql").read_text()


SPELLS = (
    AuraSpell("biting_cold", 1100501, 101590, "Biting Cold", 16, 3, 135846,
              "Suffers 30 Frost damage every 5 seconds due to extreme cold.",
              99071050, 1901100510, ((101590, 0, 3, 30, 5000, 0, 0),)),
    AuraSpell("shirtless_fury", 1100502, 101591, "Shirtless Fury", 1, 3, 136224,
              "Physical damage dealt increased by 50% and movement speed increased by 30%.",
              99071060, 1901100520, ((101591, 0, 79, 50, 0, 1, 0), (101593, 1, 31, 30, 0, 0, 0))),
    AuraSpell("flameguard", 1100503, 101592, "Flameguard", 4, 30, 135806,
              "Deals 12 Fire damage to melee attackers.",
              99071070, 1901100530, ((101592, 0, 42, 0, 0, 0, FLAMEGUARD_HELPER),)),
)


def rows(query, sql, database="fixture"):
    return [tuple(row.split("\t")) for row in query(sql, database=database).stdout.splitlines()]


def verify_world_check(query):
    schema = schema_from("sql/base/dev/world_database.sql")
    for migration in (
        "2026_10_10_01_world_classic_spell_values.sql", "2026_10_10_20_world_classic_vanilla_schema.sql",
        "2026_10_11_05_world_classic_spell_info.sql", "2026_10_11_06_world_classic_spell_twins.sql",
        "2026_10_13_11_world_classic_curse_of_the_elements.sql",
    ):
        schema.update(schema_from(f"sql/custom/world/{migration}"))

    script = (HERE / "check_world.sql").read_text()
    tables = set(re.findall(r"(?:FROM|JOIN) `([^`]+)`", script)) - {"candidate"}
    query("CREATE DATABASE test_world;", database=None)
    query("\n".join(schema[table] for table in sorted(tables)), database="test_world")
    assert not rows(query, script, "test_world"), "empty World fixture"
    query("INSERT INTO classic_spell_twin (spell_id, vanilla_spell_id) VALUES (133, 1100501);\n"
          "INSERT INTO spell_linked_spell (spell_trigger, spell_effect, comment) VALUES (133, -1100502, 'Fixture');\n"
          "INSERT INTO spell_custom_attr (entry, attributes) VALUES (1100503, 1), (950504, 1);",
          database="test_world")
    expected = {("1100501", "classic_spell_twin"), ("1100502", "spell_linked_spell"),
                ("1100503", "spell_custom_attr"), (str(FLAMEGUARD_HELPER), "spell_custom_attr")}
    for _ in range(2):
        actual = set(rows(query, script, "test_world"))
        assert actual == expected, actual


def verify_blob(query, spell_id, description, aura_description):
    blob_hash = TABLE_HASHES["hotfix_blob"]
    [(hex_blob,)] = rows(query, f"SELECT HEX(`Blob`) FROM hotfix_blob WHERE TableHash={blob_hash} "
                       f"AND RecordId={spell_id} AND locale='enUS' AND VerifiedBuild={BUILD};")
    assert bytes.fromhex(hex_blob) == f"\0{description}\0{aura_description}\0".encode("utf-8"), spell_id


def effect_payload(query, spell_id):
    values = rows(query, f"SELECT ID, EffectIndex, EffectAura, EffectBasePoints, EffectAuraPeriod, EffectMiscValue1, "
                  f"EffectTriggerSpell, Effect, ImplicitTarget1, Variance, EffectBonusCoefficient, BonusCoefficientFromAP, "
                  f"EffectRealPointsPerLevel, VerifiedBuild FROM spell_effect WHERE SpellID={spell_id} ORDER BY EffectIndex;")
    return [tuple(float(value) for value in row) for row in values]


def verify_payload(query, spell):
    spell_id = spell.spell
    assert rows(query, f"SELECT Name, VerifiedBuild FROM spell_name WHERE ID={spell_id};") == [(spell.name, str(BUILD))]
    misc = rows(query, f"SELECT ID, SchoolMask, CastingTimeIndex, DurationIndex, RangeIndex, SpellIconFileDataID, VerifiedBuild "
                f"FROM spell_misc WHERE SpellID={spell_id};")
    assert misc == [tuple(map(str, (spell.record, spell.school, 1, spell.duration, 1, spell.icon, BUILD)))], (spell.name, misc)
    expected_effects = [(*effect, 6, 1, 0, 0, 0, 0, BUILD) for effect in spell.effects]
    actual_effects = effect_payload(query, spell_id)
    assert actual_effects == expected_effects, (spell.name, actual_effects)

    verify_blob(query, spell_id, spell.tooltip, spell.tooltip)
    records = [("spell_name", spell_id), ("spell_misc", spell.record),
               *(("spell_effect", effect[0]) for effect in spell.effects)]
    if spell_id == 1100501:
        assert rows(query, f"SELECT Attributes1, Attributes2 FROM spell_misc WHERE SpellID={spell_id};") == [("67108864", "1024")]
    if spell_id == 1100502:
        assert rows(query, f"SELECT SpellVisualID FROM spell_x_spell_visual WHERE SpellID={spell_id};") == [("870",)]
        records.append(("spell_x_spell_visual", spell.record))
    if spell_id == 1100503:
        assert rows(query, f"SELECT ProcChance, ProcTypeMask1, ProcTypeMask2, ProcCharges FROM spell_aura_options "
                    f"WHERE SpellID={spell_id};") == [("100", "8", "0", "0")]
        records.append(("spell_aura_options", spell.record))
    records.append(("hotfix_blob", spell_id))

    spell_ids = str(spell_id)
    if spell_id == 1100503:
        helper = FLAMEGUARD_HELPER
        spell_ids += f", {helper}"
        assert rows(query, f"SELECT Name, VerifiedBuild FROM spell_name WHERE ID={helper};") == [(spell.name, str(BUILD))]
        assert rows(query, f"SELECT CastingTimeIndex, RangeIndex, SchoolMask, SpellIconFileDataID, "
                    f"Attributes2, Attributes3, Attributes4, Attributes5 FROM spell_misc WHERE SpellID={helper};") == [
                        ("1", "6", "4", "135806", "128", "536870912", "262144", "16384")]
        assert effect_payload(query, helper) == [(101594, 0, 0, 12, 0, 0, 0, 2, 6, 0, 0, 0, 0, BUILD)]
        assert rows(query, f"SELECT DefenseType FROM spell_categories WHERE SpellID={helper};") == [("1",)]
        verify_blob(query, helper, "Deals 12 Fire damage to the attacker.", "")
        records.extend((("spell_name", helper), ("spell_misc", 101594), ("spell_effect", 101594),
                        ("spell_categories", 101594), ("hotfix_blob", helper)))
    assert not rows(query, f"SELECT ID FROM spell_power WHERE SpellID IN ({spell_ids});"), spell.name
    assert not rows(query, f"SELECT ID FROM spell_learn_spell WHERE SpellID IN ({spell_ids}) OR LearnSpellID IN ({spell_ids});")
    assert not rows(query, f"SELECT ID FROM skill_line_ability WHERE Spell IN ({spell_ids}) OR SupercedesSpell IN ({spell_ids});")

    record_ids = ", ".join(str(record) for record in sorted({record for _, record in records}))
    manifest = rows(query, "SELECT Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild FROM hotfix_data "
                    f"WHERE RecordId IN ({record_ids}) ORDER BY Id;")
    actual_manifest = [tuple(map(int, row)) for row in manifest]
    expected_manifest = [(spell.first_push + index, spell.first_unique + index, TABLE_HASHES[table], record, 1, BUILD)
                         for index, (table, record) in enumerate(records)]
    assert actual_manifest == expected_manifest, (spell.name, actual_manifest)
    return actual_manifest


def verify_hotfixes(query):
    schema = schema_from("sql/base/dev/hotfixes_database.sql")
    tables = tuple(table for table in schema if table.startswith(("spell_", "hotfix_"))) + ("skill_line_ability",)
    query("\n".join(schema[table] for table in tables))
    query(source("sql/custom/hotfixes/2026_10_31_00_hotfixes_spell_duration_per_level.sql"))
    query(f"INSERT INTO spell_cast_times (ID, VerifiedBuild) VALUES (1, {BUILD});\n"
          f"INSERT INTO spell_range (ID, RangeMax1, RangeMax2, VerifiedBuild) VALUES (1, 0, 0, {BUILD}), (6, 100, 100, {BUILD});\n"
          f"INSERT INTO spell_duration (ID, Duration, MaxDuration, VerifiedBuild) "
          f"VALUES (3, 60000, 60000, {BUILD}), (30, 1800000, 1800000, {BUILD});")
    query("INSERT INTO spell_name (ID, Name, VerifiedBuild) VALUES (133, 'Existing Fireball', 71037);")
    query((BRIARWOOD / "install_hotfixes.sql").read_text())
    assert rows(query, "SELECT Name FROM spell_name WHERE ID=1100500;") == [("Briarwood Flame",)]

    tracked = (*TABLE_HASHES, "hotfix_data", "spell_name_locale", "hotfix_optional_data", "skill_line_ability",
               "spell_cast_times", "spell_range", "spell_duration")
    snapshot_sql = "\n".join(f"SELECT * FROM `{table}` ORDER BY 1, 2, 3;" for table in tracked)

    def snapshot():
        return query(snapshot_sql).stdout

    baseline = snapshot()

    def refuse(script, reason, expected="Blocked:"):
        before = snapshot()
        output = query(script).stdout
        assert output.startswith(expected), (reason, output)
        assert snapshot() == before, reason

    def check_late_rollback(script, verb, table):
        query(f"CREATE TRIGGER fixture_fail BEFORE {verb} ON {table} FOR EACH ROW "
              "SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'fixture rejection';")
        refuse(script, f"{verb} failure in {table}", "Failed and rolled back: fixture rejection")
        query("DROP TRIGGER fixture_fail;")

    loader = source("src/server/database/Database/Implementation/HotfixDatabase.cpp")
    manifests = {}
    for spell in SPELLS:
        install = spell.script("install")
        check_late_rollback(install, "INSERT", "hotfix_data")
        query(install)
        manifest = verify_payload(query, spell)
        manifests[spell.spell] = manifest
        for table, table_hash in TABLE_HASHES.items():
            if table == "hotfix_blob":
                continue
            for _, _, manifest_hash, record, _, _ in manifest:
                if manifest_hash != table_hash:
                    continue
                operation = table.upper()
                statement = loader.split(f"PrepareStatement(HOTFIX_SEL_{operation},", 1)[1].split(", CONNECTION_SYNCH)", 1)[0]
                select = "".join(re.findall(r'"([^"]+)"', statement)).replace("= ?", "= 1")
                actual = rows(query, f"{select} AND ID={record};")
                assert len(actual) == 1 and actual[0][0] == str(record), (table, record, actual)
        refuse(install, f"{spell.name} duplicate install")

    manifest_rows = [row for manifest in manifests.values() for row in manifest]
    assert len({row[0] for row in manifest_rows}) == len(manifest_rows), manifest_rows
    assert len({row[1] for row in manifest_rows}) == len(manifest_rows), manifest_rows
    all_installed = snapshot()
    for spell in SPELLS:
        install, uninstall = spell.script("install"), spell.script("uninstall")
        first_manifest = manifests[spell.spell][0]
        push, unique, table_hash, record, *_ = first_manifest
        query(f"DELETE FROM hotfix_data WHERE Id={push};")
        refuse(uninstall, f"{spell.name} missing manifest row")
        query(f"INSERT INTO hotfix_data VALUES ({', '.join(map(str, first_manifest))});")
        query(f"UPDATE spell_name SET Name='Fixture edit' WHERE ID={spell.spell};")
        refuse(uninstall, f"{spell.name} edited name")
        query(f"UPDATE spell_name SET Name='{spell.name}' WHERE ID={spell.spell};")
        query(f"UPDATE spell_effect SET EffectBasePoints=999 WHERE ID={spell.effects[0][0]};")
        refuse(uninstall, f"{spell.name} edited effect")
        query(f"UPDATE spell_effect SET EffectBasePoints={spell.effects[0][3]} WHERE ID={spell.effects[0][0]};")
        check_late_rollback(uninstall, "DELETE", "spell_name")
        query(uninstall)
        assert not rows(query, f"SELECT ID FROM spell_name WHERE ID={spell.spell};"), spell.name
        assert not rows(query, f"SELECT ID FROM spell_effect WHERE SpellID={spell.spell};"), spell.name
        for sibling in SPELLS:
            if sibling != spell:
                assert verify_payload(query, sibling) == manifests[sibling.spell]

        effect_id = spell.effects[-1][0]  # Use the extra Shirtless Fury effect ID when applicable.
        query(f"INSERT INTO spell_effect (ID, SpellID, VerifiedBuild) VALUES ({effect_id}, 133, 70009);")
        refuse(install, f"{spell.name} occupied auxiliary effect ID")
        query(f"DELETE FROM spell_effect WHERE ID={effect_id} AND VerifiedBuild=70009;")
        for values in ((push, 4, 17, 133), (4, unique, 17, 133), (4, 4, table_hash, record)):
            query(f"INSERT INTO hotfix_data VALUES ({', '.join(map(str, values))}, 1, {BUILD});")
            refuse(install, f"{spell.name} occupied manifest identity")
            query(f"DELETE FROM hotfix_data WHERE Id={values[0]};")
        query(f"UPDATE spell_duration SET DurationPerLevel=1 WHERE ID={spell.duration};")
        refuse(install, f"{spell.name} changed stock duration", "Blocked: a realm hotfix changes")
        query(f"UPDATE spell_duration SET DurationPerLevel=0 WHERE ID={spell.duration};")
        if spell.spell == 1100503:
            query(f"INSERT INTO spell_name (ID, Name, VerifiedBuild) VALUES ({FLAMEGUARD_HELPER}, 'Occupied helper', 70009);")
            refuse(install, "Flameguard occupied trigger spell ID")
            query(f"DELETE FROM spell_name WHERE ID={FLAMEGUARD_HELPER} AND VerifiedBuild=70009;")
        query(install)
        assert snapshot() == all_installed, f"{spell.name} failed independent reinstall"

    for spell in reversed(SPELLS):
        query(spell.script("uninstall"))
    assert snapshot() == baseline, "aura removal must preserve stock and Briarwood Flame records"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mariadb-prefix", type=Path, default=Path("/usr"))
    parser.add_argument("--library-path", default="")
    args = parser.parse_args()
    with temporary_mariadb(args.mariadb_prefix, args.library_path) as execute:
        verify_world_check(execute)
        verify_hotfixes(execute)
    print("Spell aura World check, native hotfix rows, collision guards, rollback, and independent removal passed.")
