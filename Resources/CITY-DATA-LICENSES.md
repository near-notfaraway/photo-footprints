# City Boundary Attribution

Photo Footprints city boundaries use Overture Maps Divisions release `2026-11-18.0`
and fixed Who's On First primary geometries listed in `city-sources.json`.
The SQLite resource retains every boundary's original source attribution.
Names and borders reflect these datasets, not guaranteed current official boundaries.

## Overture Maps

Divisions is made available under the Open Database License (ODbL 1.0):
https://opendatacommons.org/licenses/odbl/1-0/

Contains information from Overture Maps Foundation and its contributors, including
OpenStreetMap contributors. Contributor attribution is included in
`overture-attribution.html`; original records and licenses remain in `area.sources`.

ODbL requires attribution and share-alike for publicly used derivative databases.
When redistributing the generated database, provide the database or a reproducible
alterations file under ODbL, together with these notices and the source manifest.
The fixed-input build script preserves source precision and membership.

## Who's On First

Who's On First's own data is dedicated to the public domain under CC0:
https://creativecommons.org/publicdomain/zero/1.0/

Additional underlying geometry contributors included in this package:

- Quattroshapes, CC BY 2.0: https://creativecommons.org/licenses/by/2.0/
- Mesoshapes, CC-BY compatible; see its entry in `wof-source-readme.md`.
- Karmashapes, CC BY 4.0: https://creativecommons.org/licenses/by/4.0/
- Romania ANCPI (`ro-ancpi`), Open Government License Romania 1.0; see its entry in `wof-source-readme.md`.

The complete upstream source catalog is bundled as `wof-source-readme.md`.
Each selected primary GeoJSON's URL, commit, SHA256, geometry source and currentness
is recorded in `city-sources.json`. Unknown currentness is retained explicitly;
116 of the 1,060 supplemental geometries have `mz:is_current=-1`.
No geometric simplification or source substitution is performed.
