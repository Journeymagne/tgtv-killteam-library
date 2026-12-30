# Kill Team miniature library

Data for the Kill Team Picker on the KT24 Fork table in Tabletop Simulator. The tablet uses local previews. After selection it downloads one set from the official or custom index, plus the model script and cards. Older tables can still use the combined team files.

Miniatures come from the Workshop mod [Thundergrounds Kill Team Miniature Mode](https://steamcommunity.com/sharedfiles/filedetails/?id=3739101318); set names credit their authors. Further sets come from [KT3 operatives](https://steamcommunity.com/sharedfiles/filedetails/?id=3336372255) by Himer0551, a [collection](https://steamcommunity.com/sharedfiles/filedetails/?id=3062132207) by Slambo, a [Battleclade](https://steamcommunity.com/sharedfiles/filedetails/?id=3499857463) and the [Dragon Masters](https://steamcommunity.com/sharedfiles/filedetails/?id=3791306284) by Seaborne. Cards and the model script come from [Wen-Qualtu/kt-datacards](https://github.com/Wen-Qualtu/kt-datacards).

## Updating

1. Update the Workshop mod (or save it) and let Steam download it.
2. Run `python -I -X utf8 tools/build_library.py --dry-run` and read the list of changes.
3. Run it again without `--dry-run`, then commit and push.

The builders generate separate files in `teams/sets/` and `custom/sets/` for teams with multiple sets. After editing a combined file and its index hash by hand, run `python -I -X utf8 tools/split_sets.py` to regenerate the downloads. Run `tools/build_picker_previews.py` before embedding the picker in a table if preview models or set names changed.

A new bag in the mod must first be added to `tools/sets.json` with its team and set name. Stats and same-named weapons are aligned with the published datacards; the script prints every change it makes.

## Adding a set from another mod

1. Add the mod id, bag GUID (none for models lying on the table), team and set name to `tools/extra_sets.json`.
2. Run `python -I -X utf8 tools/import_extra.py`. It copies the models without their scripts into `tools/extra`.
3. Run `build_library.py` as above. Stats, weapons and rules of these sets are rebuilt from the published datacards.

## Custom teams

The picker's "Custom" list shows the teams of [Kill Team Studio](https://killteamcompanion.com/studio) that hold the Seal Of Approval. Studio decides who is on the list; `custom/` is a copy of their cards, tokens and dice. Teams whose players shared a set also have miniatures (grey teams on the list have none).

The workflow [Studio cards](.github/workflows/studio-cards.yml) keeps the copy up to date: it compares the teams with Studio, draws the changed ones with Studio's own renderer, rebuilds the stats, weapons and rules of their miniatures, and publishes the result. New pictures go to the branch `pictures`; older ones are in Steam Cloud. Never delete that branch or its files: cards on players' tables and in their saves point to them. A team that cannot be updated keeps its published version, and the run is marked as failed once for each version of the team.

To try a change of the tools, push it to another branch: the result goes to `<branch>-result` and `<branch>-pictures`, not to players.

To add miniatures, run `python -I -X utf8 tools/build_custom_sets.py import <team id> "<set name>" <file.json>` with a saved object or mod that holds the scripted models, then commit and push the file in `tools/custom_sets`; the workflow builds the set. The models must be in Steam Cloud.

Disciple of Khaine, GREENSKIN and VANGUARD ORGANISMS have proxies: models of other kits, matched to the operatives by their weapons and put on the base size of the datacard. They come from [40K Savage Boii Stuff](https://steamcommunity.com/sharedfiles/filedetails/?id=3156733072), [KT3 operatives](https://steamcommunity.com/sharedfiles/filedetails/?id=3336372255) and [Killteams for Dudes](https://steamcommunity.com/sharedfiles/filedetails/?id=3697250201).

`table/picker.lua` is the tablet's script, `table/tablet.png` its picture (made from `tablet.html`).
