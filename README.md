# Kill Team miniature library

Data for the Kill Team Picker, a tablet on the "KT24 Base table (Volkus fix)" table in Tabletop Simulator. The picker downloads `index.json`, the chosen team from `teams/` and `model-script.lua`.

Miniatures come from the Workshop mod [Thundergrounds Kill Team Miniature Mode](https://steamcommunity.com/sharedfiles/filedetails/?id=3739101318); set names credit their authors. Cards and the model script come from [Wen-Qualtu/kt-datacards](https://github.com/Wen-Qualtu/kt-datacards).

## Updating

1. Update the Workshop mod (or save it) and let Steam download it.
2. Run `python -I -X utf8 tools/build_library.py --dry-run` and read the list of changes.
3. Run it again without `--dry-run`, then commit and push.

A new bag in the mod must first be added to `tools/sets.json` with its team and set name. Stats and same-named weapons are aligned with the published datacards; the script prints every change it makes.

`table/picker.lua` is the tablet's script, `table/tablet.png` its picture (made from `tablet.html`).
