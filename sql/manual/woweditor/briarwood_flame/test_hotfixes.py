#!/usr/bin/env python3
"""Verify Briarwood Flame SQL with a disposable, socket-only MariaDB server."""

import argparse
from collections.abc import Iterator
from contextlib import contextmanager
import math
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
import time


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
SPELL = 1100500
AUXILIARY_RECORD = 101589
BUILD = 71037
FIRST_PUSH = 99071037
FIRST_UNIQUE = 1901100500
TABLE_HASHES = {
    "spell_name": 0x46C66698,
    "spell_misc": 0xC603EE28,
    "spell_effect": 0xF04238A5,
    "spell_power": 0xA1ACE1DF,
    "spell_categories": 0xDBE7F829,
    "spell_cooldowns": 0xF9F37C57,
    "spell_interrupts": 1720692227,
    "spell_x_spell_visual": 0x27B7A01A,
    "hotfix_blob": 0xE111669E,  # Spell.db2
}


def source(path: str) -> str:
    return subprocess.check_output(["git", "show", f"HEAD:{path}"], cwd=REPO, text=True)


def schema_from(path: str) -> dict[str, str]:
    ddl = source(path).replace("utf8mb4_0900_ai_ci", "utf8mb4_unicode_ci")
    return {name: create for create, name in re.findall(
        r"^(CREATE TABLE (?:IF NOT EXISTS )?`([^`]+)` \([\s\S]*?;)$", ddl, re.M)}


def verify_hotfixes(query):
    schema = schema_from("sql/base/dev/hotfixes_database.sql")
    tables = tuple(name for name in schema if name.startswith(("spell_", "hotfix_"))) + ("skill_line_ability",)
    query("\n".join(schema[table] for table in tables))
    query("INSERT INTO spell_name (ID, Name, VerifiedBuild) VALUES (133, 'Existing Fireball', 71037);\n"
          "INSERT INTO hotfix_data (Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild) "
          "VALUES (400, 401, 1187407512, 133, 1, 71037);")

    tracked = (*TABLE_HASHES, "hotfix_data", "spell_name_locale", "hotfix_optional_data")
    snapshot_sql = "\n".join(f"SELECT * FROM `{table}` ORDER BY 1, 2, 3;" for table in tracked)
    baseline = query(snapshot_sql).stdout
    install = (HERE / "install_hotfixes.sql").read_text()
    uninstall = (HERE / "uninstall_hotfixes.sql").read_text()

    def refuse(script, reason, expected="Blocked:"):
        before = query(snapshot_sql).stdout
        output = query(script).stdout
        assert output.startswith(expected), (reason, output)
        assert query(snapshot_sql).stdout == before, reason

    query(install)
    assert query(f"SELECT Name FROM spell_name WHERE ID={SPELL} AND VerifiedBuild={BUILD};").stdout.strip() == "Briarwood Flame"
    manifest_sql = ("SELECT Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild FROM hotfix_data "
                    f"WHERE Id BETWEEN {FIRST_PUSH} AND {FIRST_PUSH + 8} ORDER BY Id;")
    manifest = [tuple(map(int, row.split("\t"))) for row in query(manifest_sql).stdout.splitlines()]
    assert len(manifest) == 9, manifest
    assert [(push, unique) for push, unique, *_ in manifest] == [
        (FIRST_PUSH + i, FIRST_UNIQUE + i) for i in range(9)]
    assert all(status == 1 and build == BUILD for _, _, _, _, status, build in manifest), manifest
    ids_by_hash = {table_hash: record for _, _, table_hash, record, _, _ in manifest}
    assert ids_by_hash.keys() == set(TABLE_HASHES.values()), manifest

    loader = source("src/server/database/Database/Implementation/HotfixDatabase.cpp")
    for table, table_hash in TABLE_HASHES.items():
        record = ids_by_hash[table_hash]
        assert record == (SPELL if table in ("spell_name", "hotfix_blob") else AUXILIARY_RECORD), manifest
        if table == "hotfix_blob":
            rows = query(f"SELECT HEX(`Blob`) FROM hotfix_blob WHERE TableHash={table_hash} "
                         f"AND RecordId={record} AND locale='enUS' AND VerifiedBuild={BUILD};").stdout
            assert bytes.fromhex(rows) == b"\0Hurls a bolt of flame at the enemy, causing 75 to 100 Fire damage.\0\0", rows
            continue
        relation = f"SpellID={SPELL}" if table != "spell_name" else f"ID={SPELL}"
        assert query(f"SELECT ID, VerifiedBuild FROM {table} WHERE {relation};").stdout.strip() == f"{record}\t{BUILD}"
        operation = table.upper()
        statement = loader.split(f"PrepareStatement(HOTFIX_SEL_{operation},", 1)[1].split(", CONNECTION_SYNCH)", 1)[0]
        select = "".join(re.findall(r'"([^"]+)"', statement)).replace("= ?", "= 1")
        assert query(f"{select} AND ID={record};").stdout.split("\t", 1)[0] == str(record), table

    assert query(f"SELECT SchoolMask, CastingTimeIndex, RangeIndex, SpellIconFileDataID "
                 f"FROM spell_misc WHERE SpellID={SPELL};").stdout.strip() == "4\t5\t4\t135812"
    assert query(f"SELECT PowerType, ManaCost FROM spell_power WHERE SpellID={SPELL};").stdout.strip() == "0\t50"
    assert query(f"SELECT StartRecoveryTime FROM spell_cooldowns WHERE SpellID={SPELL};").stdout.strip() == "1500"
    assert query(f"SELECT InterruptFlags FROM spell_interrupts WHERE SpellID={SPELL};").stdout.strip() == "15"
    assert query(f"SELECT SpellVisualID FROM spell_x_spell_visual WHERE SpellID={SPELL};").stdout.strip() == "67"
    effect = query(f"SELECT Effect, EffectIndex, ImplicitTarget1, EffectBasePoints, Variance "
                   f"FROM spell_effect WHERE SpellID={SPELL};").stdout.split()
    assert effect[:3] == ["2", "0", "6"] and float(effect[3]) == 87.5 and math.isclose(float(effect[4]), 0.27), effect
    assert query(f"SELECT COUNT(*) FROM spell_learn_spell WHERE SpellID={SPELL} OR LearnSpellID={SPELL};").stdout.strip() == "0"
    refuse(install, "duplicate install")

    query(f"UPDATE spell_name SET Name='Local Edit' WHERE ID={SPELL};")
    refuse(uninstall, "changed spell name")
    query(f"UPDATE spell_name SET Name='Briarwood Flame' WHERE ID={SPELL};")
    saved_row = ", ".join(map(str, manifest[-1]))
    query(f"DELETE FROM hotfix_data WHERE Id={manifest[-1][0]};")
    refuse(uninstall, "missing manifest row")
    query(f"INSERT INTO hotfix_data VALUES ({saved_row});")
    query("CREATE TRIGGER reject_spell_name BEFORE DELETE ON spell_name FOR EACH ROW "
          "SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'fixture rejection';")
    refuse(uninstall, "late uninstall failure preserves all rows", "Failed and rolled back: fixture rejection")
    query("DROP TRIGGER reject_spell_name;")
    query(uninstall)
    assert query(snapshot_sql).stdout == baseline, "uninstall or unrelated rows"

    for table, columns, values, where in (
        ("spell_name", "ID, Name, VerifiedBuild", f"{SPELL}, 'Collision', 70009", f"ID={SPELL}"),
        ("spell_power", "ID, SpellID, VerifiedBuild", f"200, {SPELL}, {BUILD}", "ID=200"),
        ("spell_power", "ID, SpellID, VerifiedBuild", f"{AUXILIARY_RECORD}, 133, 70009", f"ID={AUXILIARY_RECORD}"),
        ("hotfix_blob", "TableHash, RecordId, locale, `Blob`, VerifiedBuild",
         f"{TABLE_HASHES['hotfix_blob']}, {SPELL}, 'enUS', X'00', {BUILD}", f"RecordId={SPELL}"),
        ("hotfix_data", "Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild",
         f"{FIRST_PUSH}, 220, 17, 200, 1, {BUILD}", "TableHash=17"),
        ("hotfix_data", "Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild",
         f"220, {FIRST_UNIQUE}, 17, 200, 1, {BUILD}", "TableHash=17"),
        ("hotfix_data", "Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild",
         f"220, 221, {TABLE_HASHES['spell_power']}, {AUXILIARY_RECORD}, 1, {BUILD}", "Id=220"),
    ):
        query(f"INSERT INTO {table} ({columns}) VALUES ({values});")
        refuse(install, f"{table} collision")
        query(f"DELETE FROM {table} WHERE {where};")

    query("CREATE TRIGGER reject_manifest BEFORE INSERT ON hotfix_data FOR EACH ROW "
          "SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'fixture rejection';")
    refuse(install, "late manifest write rolls back all typed records", "Failed and rolled back: fixture rejection")
    query("DROP TRIGGER reject_manifest;")
    assert query(snapshot_sql).stdout == baseline


def verify_world_check(query):
    schema = schema_from("sql/base/dev/world_database.sql")
    for filename in (
        "2026_10_10_01_world_classic_spell_values.sql", "2026_10_10_20_world_classic_vanilla_schema.sql",
        "2026_10_11_05_world_classic_spell_info.sql", "2026_10_11_06_world_classic_spell_twins.sql",
        "2026_10_13_11_world_classic_curse_of_the_elements.sql",
    ):
        schema.update(schema_from(f"sql/custom/world/{filename}"))

    script = (HERE / "check_world.sql").read_text()
    tables = re.findall(r"FROM `([^`]+)`", script)
    query("CREATE DATABASE test_world;", database=None)
    query("\n".join(schema[table] for table in tables), database="test_world")
    assert not query(script, database="test_world").stdout.strip()
    query(f"INSERT INTO classic_spell_twin (spell_id, vanilla_spell_id) VALUES (133, {SPELL});\n"
          f"INSERT INTO spell_linked_spell (spell_trigger, spell_effect, comment) VALUES (133, -{SPELL}, 'Fixture');",
          database="test_world")
    expected = {"classic_spell_twin", "spell_linked_spell"}
    for _ in range(2):
        assert set(query(script, database="test_world").stdout.splitlines()) == expected


@contextmanager
def temporary_mariadb(prefix: Path, library_path: str) -> Iterator:
    env = os.environ.copy()
    if library_path:
        env["LD_LIBRARY_PATH"] = library_path
    with TemporaryDirectory(prefix="woweditor-flame-") as directory:
        scratch = Path(directory)
        data, socket, log = scratch / "data", scratch / "db.sock", scratch / "server.log"
        paths = ["--no-defaults", f"--basedir={prefix}", f"--datadir={data}"]
        init = subprocess.run([str(prefix / "bin/mariadb-install-db"), *paths,
                               "--auth-root-authentication-method=normal", "--skip-test-db"],
                              text=True, capture_output=True, env=env)
        assert init.returncode == 0, init.stdout + init.stderr
        client = [str(prefix / "bin/mariadb"), "--no-defaults", "--protocol=SOCKET", f"--socket={socket}",
                  "--user=root", "--batch", "--skip-column-names"]
        server = subprocess.Popen([str(prefix / "sbin/mariadbd"), *paths, "--skip-networking", f"--socket={socket}",
                                   f"--pid-file={scratch / 'db.pid'}", f"--log-error={log}"], env=env)

        def query(sql, check=True, database="fixture"):
            cmd = client + ([database] if database else [])
            result = subprocess.run(cmd, text=True, input=sql, capture_output=True, env=env)
            if check and result.returncode:
                raise RuntimeError(result.stderr + "\n" + sql)
            return result

        try:
            for _ in range(100):
                if query("SELECT 1;", check=False, database=None).returncode == 0:
                    break
                if server.poll() is not None:
                    raise RuntimeError(log.read_text())
                time.sleep(0.1)
            else:
                raise RuntimeError(log.read_text())
            query("CREATE DATABASE fixture;", database=None)
            yield query
        finally:
            if server.poll() is None:
                server.terminate()
                server.wait(timeout=15)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mariadb-prefix", type=Path, default=Path("/usr"))
    parser.add_argument("--library-path", default="")
    args = parser.parse_args()
    with temporary_mariadb(args.mariadb_prefix, args.library_path) as execute:
        verify_world_check(execute)
        verify_hotfixes(execute)
    print("Briarwood Flame World check, hotfix loader rows, install, collisions, rollback and uninstall passed.")
