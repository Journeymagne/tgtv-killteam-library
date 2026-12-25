"""Copies the sets listed in tools/extra_sets.json from other mods into tools/extra.

    python -I -X utf8 tools/import_extra.py [folder with <workshop id>.json files]

Each entry names the Workshop id, the bag ("" = models lying on the table) and
the team and set name for the library. The mod must be on this computer. Model
scripts are not copied: the picker uses the common one. Run build_library.py
afterwards.
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLDERS = [Path(r'X:\SteamLibrary\steamapps\common\Tabletop Simulator\Tabletop Simulator_Data\Mods\Workshop')]
FIGURES = ('Custom_Model', 'Custom_Assetbundle', 'Figurine_Custom')


def plain(text):
    return re.sub(r'\s+', ' ', re.sub(r'\[[^\]]*\]|\{[^}]*\}', '', text or '')).strip()


def state_of(obj):
    text = obj.get('LuaScriptState') or ''
    return json.loads(text) if text.startswith('{') else {}


def figures(objects):
    return [o for o in objects if o.get('Name') in FIGURES and len(plain(o.get('Nickname'))) > 2]


def bags(objects):
    for obj in objects:
        inside = obj.get('ContainedObjects') or []
        if figures(inside):
            yield obj, figures(inside)
        yield from bags(inside)


def load(mod):
    for folder in FOLDERS:
        if (folder / f'{mod}.json').exists():
            return json.loads((folder / f'{mod}.json').read_text(encoding='utf-8-sig'))
    raise SystemExit(f'{mod}.json is not on this computer: subscribe to the mod and load it once.')


def main():
    FOLDERS[:0] = [Path(a) for a in sys.argv[1:]]
    out = ROOT / 'tools/extra'
    out.mkdir(exist_ok=True)
    mods = {}
    for entry in json.loads((ROOT / 'tools/extra_sets.json').read_text(encoding='utf-8')):
        table = mods.setdefault(entry['mod'], load(entry['mod']))['ObjectStates']
        if 'guid' in entry:
            found = [f for bag, f in bags(table) if bag['GUID'] == entry['guid']]
            if any(f != found[0] for f in found):  # the same bag may lie in several places
                raise SystemExit(f'{entry["name"]}: different bags share the id {entry["guid"]}')
            if not found:
                raise SystemExit(f'{entry["name"]}: bag {entry["guid"]} found {len(found)} times')
            objects = found[0]
        else:
            objects = [o for o in figures(table) if 'KTUIMini' in (o.get('Tags') or []) or state_of(o).get('stats')]
        # Some sets keep their data in the script: take it from the same operative of another set.
        donors = {}
        if 'data' in entry:
            for _, found in bags(mods.setdefault(entry['data'], load(entry['data']))['ObjectStates']):
                donors.update({plain(o['Nickname']).split()[-1]: state_of(o) for o in found if state_of(o).get('stats')})
        def clean(obj, parent=None):  # another state of a model (a different head) may have no data of its own
            state = state_of(obj) or donors.get(plain(obj['Nickname']).split()[-1]) or json.loads(json.dumps(parent or {}))
            if not state.get('stats'):
                raise SystemExit(f'{entry["name"]}: {plain(obj["Nickname"])} has no operative data')
            for key in ('owner', 'savePos', 'order', 'ready'):
                state.pop(key, None)
            obj['LuaScriptState'] = json.dumps(state, ensure_ascii=False, separators=(',', ':'))
            for key in ('LuaScript', 'XmlUI'):
                obj[key] = ''
            for key in ('CustomUIAssets', 'AttachedVectorLines'):
                obj.pop(key, None)
            for other in (obj.get('States') or {}).values():
                clean(other, state)

        for obj in objects:
            clean(obj)
        name = f'{entry["team"]}-{entry["mod"]}{"-" + entry["guid"] if "guid" in entry else ""}.json'
        text = json.dumps({'team': entry['team'], 'name': entry['name'], 'mod': entry['mod'], 'objects': objects},
                          ensure_ascii=False, separators=(',', ':'))
        (out / name).write_text(text, encoding='utf-8', newline='')
        print(name, len(objects), 'models', len(text) // 1024, 'KB')


main()
