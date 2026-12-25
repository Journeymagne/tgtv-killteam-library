# Kill Team miniature library

Data for the Kill Team Picker, a tablet on the "KT24 Base table (Volkus fix)" table in Tabletop Simulator. The picker downloads `index.json`, the chosen team from `teams/` and `model-script.lua`.

Miniatures come from the Workshop mod [Thundergrounds Kill Team Miniature Mode](https://steamcommunity.com/sharedfiles/filedetails/?id=3739101318); set names credit their authors. Further sets come from [KT3 operatives](https://steamcommunity.com/sharedfiles/filedetails/?id=3336372255) by Himer0551, a [collection](https://steamcommunity.com/sharedfiles/filedetails/?id=3062132207) by Slambo, a [Battleclade](https://steamcommunity.com/sharedfiles/filedetails/?id=3499857463) and the [Dragon Masters](https://steamcommunity.com/sharedfiles/filedetails/?id=3791306284) by Seaborne. Cards and the model script come from [Wen-Qualtu/kt-datacards](https://github.com/Wen-Qualtu/kt-datacards).

## Updating

1. Update the Workshop mod (or save it) and let Steam download it.
2. Run `python -I -X utf8 tools/build_library.py --dry-run` and read the list of changes.
3. Run it again without `--dry-run`, then commit and push.

A new bag in the mod must first be added to `tools/sets.json` with its team and set name. Stats and same-named weapons are aligned with the published datacards; the script prints every change it makes.

## Adding a set from another mod

1. Add the mod id, bag GUID (none for models lying on the table), team and set name to `tools/extra_sets.json`.
2. Run `python -I -X utf8 tools/import_extra.py`. It copies the models without their scripts into `tools/extra`.
3. Run `build_library.py` as above. Stats, weapons and rules of these sets are rebuilt from the published datacards.

`table/picker.lua` is the tablet's script, `table/tablet.png` its picture (made from `tablet.html`).
