"""Miniatures of the custom teams: custom/<team id>-models.json for the picker.

    python -I -X utf8 tools/build_custom_sets.py import <team id> <set name> <saved object or mod .json>
    python -I -X utf8 tools/build_custom_sets.py [team id ...]

`import` copies the scripted models of a file into tools/custom_sets, without
their scripts and the traces of past games. Otherwise the imported sets of the
named teams (all without a name) are built: stats, weapons, rules and tooltips come
from the team's current version in Kill Team Studio. build_custom.cjs does this and
lists the sets.
"""
import json, re, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # python -I leaves it out
import build_library as library

ROOT = library.ROOT
SETS = ROOT / 'tools/custom_sets'
STUDIO = 'https://killteamcompanion.com/api/studio/library/'
# Weapons renamed in Studio after the models were made.
RENAMED = {'Relic autopistol': 'Relic las pistol', 'Autopistol': 'Las pistol'}
# Clearer names than Studio's; the original name finds the datacard.
NAMES = {'DEATH CULT INITIATE (copy)': 'Death Cult Initiate (Battlesword)', 'Noise Marine HEAVY Gunner': 'Noise Marine Heavy Gunner',
         'Noise Marine warrior': 'Noise Marine Warrior'}
HOSTS = ('steamusercontent-a.akamaihd.net',)


library.add_missing = False  # the authors chose the weapons, and some mark melee weapons as ranged


def text_of(value):
    """Studio's markup as plain text, without emoji (the game cannot show them)."""
    text = re.sub(r'\[/?color[^\]]*\]|\*\*|__', '', str(value or ''))
    text = re.sub('[\u2600-\u27bf\ufe0f\U00010000-\U0010ffff]', '', text)
    return re.sub(r'[ \t]+', ' ', text).strip()


def rule(item):
    name, text = text_of(item.get('name')), text_of(item.get('body'))
    if not name:  # "Name: text" in one field
        found = re.match(r'([^:\n]{1,60}):+\s*(.*)', text, re.S)
        name, text = found.groups() if found else (text[:40], text)
    return {'name': name.strip(), 'text': text.strip()}


def card_of(operative):
    """An operative of a Studio project in the form of a published datacard."""
    stats, weapons = operative['stats'], []
    for weapon in operative.get('weapons') or []:
        name, mode = text_of(weapon['name']), text_of(weapon.get('mode'))
        if mode.lower().startswith(name.lower()):  # "Plasma pistol (standard)" or just the name again
            mode = mode[len(name):].strip(' ()')
        name += f' ({mode})' if mode else ''
        rules = re.sub(r"''|\u2033|\u201d", '"', text_of(weapon.get('rules')))
        weapons.append({'name': name, 'type': weapon['kind'], 'weapon_rules': {}, 'stats': {
            'ATK': weapon['attacks'], 'HIT': weapon['hit'], 'DMG': weapon['damage'], 'WR': rules}})
    return {'name': text_of(operative['name']), 'keywords': [k for k in map(text_of, operative.get('keywords') or []) if k],
            'stats': {'APL': stats['APL'], 'Move': stats['MOVE'], 'Save': stats['SAVE'], 'Wounds': stats['WOUNDS']},
            'weapons': weapons, 'abilities': [rule(a) for a in operative.get('abilities') or []],
            'actions': [rule(a) for a in operative.get('actions') or []], 'base_size': operative.get('baseSize')}


def addresses(value):
    if isinstance(value, dict):
        for key, inner in value.items():
            if key.endswith('URL') and inner:
                yield value, key
            else:
                yield from addresses(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from addresses(inner)


def take(team, name, path):
    table = json.loads(Path(path).read_text(encoding='utf-8-sig'))['ObjectStates']

    def models(objects):
        for obj in objects:
            state = obj.get('LuaScriptState') or ''
            if obj.get('Name') in ('Custom_Model', 'Custom_Assetbundle', 'Figurine_Custom') and state.startswith('{') and json.loads(state).get('stats'):
                yield obj
            else:
                yield from models(obj.get('ContainedObjects') or [])

    def clean(obj):
        state = json.loads(obj['LuaScriptState']) if (obj.get('LuaScriptState') or '').startswith('{') else {}
        for key in library.GAME_STATE + ('node',):
            state.pop(key, None)
        obj['LuaScriptState'] = json.dumps(state, ensure_ascii=False, separators=(',', ':')) if state else ''
        obj['LuaScript'] = obj['XmlUI'] = ''
        for key in ('CustomUIAssets', 'AttachedVectorLines'):
            obj.pop(key, None)
        for other in list((obj.get('States') or {}).values()) + (obj.get('ChildObjects') or []):
            clean(other)

    found = list(models(table))
    if not found:
        raise SystemExit('The file has no scripted models.')
    for obj in found:
        clean(obj)
    SETS.mkdir(exist_ok=True)
    text = json.dumps({'team': team, 'name': name, 'objects': found}, ensure_ascii=False, separators=(',', ':'))
    (SETS / f'{team}.json').write_text(text, encoding='utf-8', newline='')
    print(team, len(found), 'models')


def build(teams):
    for path in sorted(SETS.glob('*.json')):
        if teams and path.stem not in teams:
            continue
        # The old address of the Steam file server no longer answers.
        text = re.sub(r'https?://cloud-3\.steamusercontent\.com', 'https://' + HOSTS[0], path.read_text(encoding='utf-8'))
        entry = json.loads(text)
        project = json.loads(library.fetch(STUDIO + entry['team']))['project']
        slug = 'custom-' + entry['team']
        library.card_cache[slug] = {library.norm(o['name']): card_of(o) for o in project['operatives']}
        print(f'== {path.stem}: {entry["name"]}, version of {text_of(project["team"].get("name"))}')
        team_name = text_of(project['team'].get('name'))
        sets = []
        for item in [entry, *entry.get('alternatives', [])]:
            models = []
            for obj in item['objects']:
                obj['Nickname'] = re.sub(r'(\}\s*)(?:The\s+)?' + re.escape(team_name) + r'\s+(?=\S)', r'\1', obj['Nickname'], flags=re.I)
                for old, new in RENAMED.items():
                    if library.base_weapon(new) in {library.base_weapon(w['name']) for c in library.card_cache[slug].values() for w in c['weapons']}:
                        obj['Description'] = re.sub(r'(\][MR]\[-\]\s*)' + old + r'\b', r'\1' + new, obj.get('Description', ''))
                state = library.prepare(slug, obj, True)
                old = library.model_name(obj['Nickname'])
                if old in NAMES:
                    obj['Nickname'] = obj['Nickname'].replace(old, NAMES[old])
                    obj['Description'] = re.sub('^' + re.escape(old), NAMES[old], obj['Description'], flags=re.I)
                    state['name'] = state['info']['name'] = state['info']['modelType'] = NAMES[old]
                    obj['LuaScriptState'] = json.dumps(state, ensure_ascii=False, separators=(',', ':'))
                weapons = [re.sub(r'\s*\([^)]*\)$', '', library.weapon_name(w)) for w in state['info']['weapons']]
                for holder, key in addresses(obj):
                    if holder[key].split('/')[2] not in HOSTS:
                        raise SystemExit(f'{obj["Nickname"]}: {holder[key]} is not in Steam Cloud')
                models.append({'name': library.model_name(obj['Nickname']), 'gear': ', '.join(dict.fromkeys(weapons)),
                               'base': library.base_inches(state), 'operative': True, 'wounds': state['wounds'],
                               'json': json.dumps(obj, ensure_ascii=False, separators=(',', ':'))})
            models.sort(key=lambda m: (m['name'].lower(), m['gear']))
            preview = max(range(len(models)), key=lambda i: (models[i]['wounds'], -i)) + 1
            if item.get('preview_name'):
                preview = next((i for i, m in enumerate(models, 1) if m['name'] == item['preview_name']), preview)
            for model in models:
                del model['wounds']
                print('  ', model['name'], '|', model['gear'])
            sets.append({'name': item['name'], 'preview': preview, 'models': models})
        out = json.dumps({'schema': 1, 'sets': sets}, ensure_ascii=False, separators=(',', ':'))
        if re.search(r'7656119\d{10}|setLuaScript', out):
            raise SystemExit('A model still holds a Steam ID or a script writer.')
        (ROOT / 'custom').mkdir(exist_ok=True)
        (ROOT / f'custom/{entry["team"]}-models.json').write_text(out, encoding='utf-8', newline='')
        missing = set(library.card_cache[slug]) - {library.norm(json.loads(json.loads(m['json'])['LuaScriptState'])['name']) for item in sets for m in item['models']}
        if missing:
            print('   NO MODEL FOR:', ', '.join(sorted(missing)))
    print('\n'.join(library.notes))


if sys.argv[1:2] == ['import']:
    take(*sys.argv[2:5])
else:
    build(sys.argv[1:])
