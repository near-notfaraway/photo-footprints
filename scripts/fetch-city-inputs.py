#!/usr/bin/env python3
"""Fetch the fixed public release projections and fixed WOF primary files, never photo data."""
import argparse
import importlib.util
import json
from pathlib import Path
import shutil
import urllib.request

REPO = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("city_build", Path(__file__).with_name("build-city-data.py"))
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)


def fetch(destination, manifest):
    import duckdb
    if destination.exists():
        raise ValueError("Choose an unused input directory; never overwrite existing sources")
    destination.mkdir(parents=True)
    db = duckdb.connect(config={"threads": "2", "memory_limit": "1GB",
                                "extension_directory": str(destination / "extensions"),
                                "temp_directory": str(destination / "scratch")})
    db.execute("INSTALL httpfs")
    db.execute("LOAD httpfs")
    db.execute("SET s3_region='us-west-2'")
    db.execute("""
        CREATE TEMP TABLE cities AS
        SELECT id,country,region,names,class,wikidata,hierarchies
        FROM read_parquet(?,hive_partitioning=true) WHERE class IN ('city','megacity')
    """, [manifest["division_url"]])
    db.execute("""
        CREATE TEMP TABLE parents AS
        SELECT id,country,region,wikidata,names,subtype,hierarchies
        FROM read_parquet(?,hive_partitioning=true)
        WHERE wikidata IN (SELECT DISTINCT wikidata FROM cities WHERE wikidata IS NOT NULL)
          AND class IS DISTINCT FROM 'city' AND class IS DISTINCT FROM 'megacity'
    """, [manifest["division_url"]])
    # Reproduce the fixed source projection; the packer checks every hierarchy chain.
    db.execute("""
        CREATE TEMP TABLE links AS
        SELECT id AS city_id,id AS boundary_id FROM cities
        UNION
        SELECT c.id,p.id FROM cities c JOIN parents p
          ON c.wikidata=p.wikidata AND c.country=p.country
        WHERE list_contains(list_transform(c.hierarchies[1],lambda x:x.division_id),p.id)
    """)
    db.execute("""
        CREATE TEMP TABLE covered AS
        SELECT DISTINCT l.city_id,a.division_id AS boundary_id,a.country,a.id AS area_id
        FROM read_parquet(?,hive_partitioning=true) a JOIN links l ON a.division_id=l.boundary_id
        WHERE a.is_territorial
    """, [manifest["area_urls"]])
    db.execute("""
        CREATE TEMP TABLE geometry AS
        SELECT id,division_id,country,bbox,geometry,sources
        FROM read_parquet(?,hive_partitioning=true)
        WHERE id IN (SELECT DISTINCT area_id FROM covered)
    """, [manifest["area_urls"]])
    for table in ("cities", "parents", "covered", "geometry"):
        db.sql(f"SELECT * FROM {table}").write_parquet(str(destination / f"overture-global-{table}.parquet"))
    db.close()
    for name in ("overture-attribution.html", "wof-source-readme.md"):
        shutil.copyfile(REPO / "Resources" / name, destination / name)
    folder = destination / "wof-primary-system-cert-candidates"
    folder.mkdir()
    for row in manifest["fallback_source_rows"]:
        path = folder / f"{row['id']}.geojson"
        with urllib.request.urlopen(row["url"], timeout=60) as response, path.open("wb") as output:
            shutil.copyfileobj(response, output)
        if builder.sha256(path) != row["sha256"]:
            raise ValueError(f"WOF source digest mismatch: {row['id']}")
    for row in manifest["inputs"]:
        path = destination / row["filename"]
        actual = builder.parquet_digest(path) if "logical_sha256" in row else builder.sha256(path)
        if actual != row.get("logical_sha256", row["sha256"]):
            raise ValueError(f"Projection or attribution digest mismatch: {path.name}")
    print("Fixed public inputs verified; generate the database with build-city-data.py --rebuild")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--plan", action="store_true", help="List fixed network sources without fetching or writing")
    args = parser.parse_args()
    manifest = json.loads((REPO / "Resources/city-sources.json").read_bytes())
    if args.plan:
        print(json.dumps({"division": manifest["division_url"], "areas": manifest["area_urls"],
                          "wof": [row["url"] for row in manifest["fallback_source_rows"]]}, indent=2))
    else:
        fetch(args.output_dir, manifest)
