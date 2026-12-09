"""Check source reproducibility without network access or private photo data."""
import importlib.util
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("city_build", Path(__file__).with_name("build-city-data.py"))
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)


class CityBuildTests(unittest.TestCase):
    def test_parquet_digest_ignores_row_order_but_preserves_content(self):
        import duckdb
        with tempfile.TemporaryDirectory(prefix="city-logical-digest-") as temporary:
            root = Path(temporary)
            db = duckdb.connect()
            for name, query in [("a", "SELECT * FROM (VALUES (1,'one'),(2,'two'))"),
                                ("b", "SELECT * FROM (VALUES (2,'two'),(1,'one'))"),
                                ("c", "SELECT * FROM (VALUES (1,'one'),(2,'changed'))")]:
                db.sql(query).write_parquet(str(root / f"{name}.parquet"))
            db.close()
            self.assertEqual(builder.parquet_digest(root / "a.parquet"), builder.parquet_digest(root / "b.parquet"))
            self.assertNotEqual(builder.parquet_digest(root / "a.parquet"), builder.parquet_digest(root / "c.parquet"))

    def test_conflicting_hierarchy_chains_remain_unresolved(self):
        chains = [[{"division_id": "a"}], [{"division_id": "b"}]]
        self.assertIsNone(builder.highest(chains, {"a", "b"}))

    def test_representative_prefers_primary_and_largest_member(self):
        from shapely.geometry import MultiPolygon, box
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.executescript("""
            CREATE TABLE city(country,entity);
            CREATE TABLE area(id,wkb,layer);
            CREATE TABLE city_area(area_rowid,country,entity);
            INSERT INTO city VALUES ('CN','one');
            INSERT INTO city_area VALUES (1,'CN','one'),(2,'CN','one');
        """)
        db.executemany("INSERT INTO area VALUES (?,?,?)", [
            ("primary", MultiPolygon([box(0, 0, 1, 1), box(4, 4, 6, 6)]).wkb, 0),
            ("fallback", box(10, 10, 30, 30).wkb, 1),
        ])
        digest = builder.add_city_points(db)
        self.assertEqual(db.execute("SELECT * FROM city_point").fetchall(), [("CN", "one", 5, 5)])
        self.assertEqual(len(digest), 64)

    @unittest.skipUnless(os.environ.get("CITY_SOURCE_TEST_PATH"), "Needs fixed public inputs")
    def test_rebuild_without_prototype(self):
        source = Path(os.environ["CITY_SOURCE_TEST_PATH"])
        manifest = Path(__file__).resolve().parents[1] / "Resources/city-sources.json"
        content = json.loads(manifest.read_bytes())
        with tempfile.TemporaryDirectory(prefix="public-city-rebuild-") as temporary:
            root = Path(temporary)
            for row in content["inputs"]:
                (root / row["filename"]).symlink_to(source / row["filename"])
            (root / "wof-primary-system-cert-candidates").symlink_to(
                source / "wof-primary-system-cert-candidates", target_is_directory=True)
            output = root / "cities.sqlite"
            builder.build(root, output, manifest, True)
            db = sqlite3.connect(output)
            self.assertEqual(db.execute("PRAGMA quick_check").fetchone(), ("ok",))
            self.assertEqual(db.execute("SELECT count(*) FROM area").fetchone(), (9664,))
            self.assertEqual(db.execute("SELECT count(*) FROM area WHERE layer=1").fetchone(), (1060,))
            db.close()


if __name__ == "__main__":
    unittest.main()
