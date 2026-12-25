"""Builds the miniature library from the Workshop mod "Thundergrounds Kill Team Miniature Mode".

    python -I -X utf8 tools/build_library.py [path to the mod json] [--dry-run]

Every bag of models in the mod becomes a set of its team (tools/sets.json maps
bags to teams). Stats and same-named weapons are aligned with the team's
published datacards. Models are stored without their script: the picker inserts
model-script.lua when it spawns them. Prints what changed since the last build.
"""
import hashlib, json, re, sys, unicodedata, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOD = Path(r'X:\SteamLibrary\steamapps\common\Tabletop Simulator\Tabletop Simulator_Data\Mods\Workshop\3739101318.json')
CARDS = 'https://raw.githubusercontent.com/Wen-Qualtu/kt-datacards/main/output/'
EXTENDER = CARDS + '_generic-tts-objects/scripts/ktui-extender/'
SCRIPT_MARK = '@KT_MODEL_SCRIPT@'
# Inquisitorial Agents take operatives from these teams.
EXTRA_CARDS = {'inquisitorial-agents': ['exaction-squad', 'death-korps', 'kasrkin', 'imperial-navy-breachers']}
# The mod spells these differently from the datacards.
ALIASES = {'elucia vayne': 'elucia vhane', 'locatr': 'lokatr', 'ventriloquar': 'ventrilokar'}
# Published datacard values that look like extraction errors: keep the mod's.
KEEP = {('ratlings', 'ratling bomber', 'Wounds')}
# Script blocks of a model that are kept next to the standard script.
KEPT_BLOCKS = ('KT_MODEL_FACING',)
# Fields of a saved state that belong to a past game, not to the model.
GAME_STATE = ('owner', 'savePos', 'order', 'ready', 'move_action', 'display_arrows')

notes = []


def fetch(url):
    with urllib.request.urlopen(url) as response:
        return response.read().decode('utf-8')


def norm(text):
    text = re.sub('[\u2010-\u2015]', '-', re.sub("['\u2018\u2019]", '', str(text or '')))
    text = unicodedata.normalize('NFKD', text).encode('ascii', 'ignore').decode().lower()
    text = re.sub(r'\[[^\]]*\]|\{[^}]*\}', '', text)
    return re.sub(r'[^a-z0-9]+', ' ', text).strip()


def plain(text):
    return re.sub(r'\s+', ' ', re.sub(r'\[/?[^\]\s]*\]|\{[^}]*\}', '', text or '')).strip()


def model_name(nickname):
    return re.sub(r'^[EC] (?=\S)', '', plain(nickname))


def weapon_name(weapon):
    name = weapon.get('plain_name') or re.sub(r'^\s*(\[[0-9A-Fa-f]{6}\][MR]\[-\]|\([MR]\))\s*', '', weapon.get('name', ''))
    return plain(name)


def number(value):
    found = re.match(r'\s*(\d+)', str(value or ''))
    return int(found.group(1)) if found else None


card_cache = {}


def cards_of(slug):
    if slug not in card_cache:
        try:
            data = json.loads(fetch(f'{CARDS}{slug}/data/{slug}-team-data.json'))
            card_cache[slug] = {norm(c['name']): c for c in data['datacards']}
        except Exception as error:
            notes.append(f'{slug}: no datacards ({error})')
            card_cache[slug] = {}
    return card_cache[slug]


def find_card(slug, state, nickname):
    info = state.get('info') or {}
    keys = []
    for text in (model_name(nickname), info.get('modelType'), info.get('name')):
        for key in (norm(text), norm(re.sub(r'\s(w/|with |LC$|\().*$', '', text or '')), norm(re.sub(r'\sLC$', '', text or ''))):
            key = ALIASES.get(key, key)
            if key and key not in keys:
                keys.append(key)
    for source in [slug] + EXTRA_CARDS.get(slug, []):
        cards = cards_of(source)
        for key in keys:
            if key in cards:
                return cards[key]
        for key in keys:
            words = set(key.split())
            close = sorted((len(set(name.split()) ^ words), name) for name in cards
                           if words <= set(name.split()) or set(name.split()) <= words)
            if close and (len(close) == 1 or close[0][0] < close[1][0]):
                return cards[close[0][1]]
    return None


def align(slug, obj, state):
    """Bring stats and same-named weapons to the published datacard."""
    label = f'{slug}: {model_name(obj["Nickname"])}'
    card = find_card(slug, state, obj['Nickname'])
    if not card:
        notes.append(f'{label}: no datacard found, stats left as in the mod')
        return
    stats = state['stats']
    text = obj.get('Description', '')
    wanted = {'APL': number(card.get('apl')), 'Move': number(card.get('movement')),
              'Save': number(card.get('save')), 'Wounds': number(card.get('wounds'))}
    for key, value in wanted.items():
        if value is None or stats.get(key) == value or (slug, norm(card['name']), key) in KEEP:
            continue
        notes.append(f'{label}: {key} {stats.get(key)} -> {value}')
        stats[key] = value
        pattern = r'(\]' + key.upper() + r'\[-\]\s*(?:\[[0-9A-Fa-f]{6}\])?)\d+'
        text = re.sub(pattern, lambda m: m.group(1) + str(value), text, count=1)
        if key == 'Wounds':
            obj['Nickname'] = re.sub(r'\{\d+/\d+\}', '{%d/%d}' % (value, value), obj['Nickname'])
    by_name = {norm(w['name']): w for w in card.get('weapons') or []}
    for weapon in (state.get('info') or {}).get('weapons') or []:
        source = by_name.get(norm(weapon_name(weapon)))
        have = weapon.get('stats') or {}
        if not source or 'ATK' not in have:
            continue
        for key, field in (('ATK', 'attacks'), ('HIT', 'hit'), ('DMG', 'damage')):
            value = str(source.get(field) or '').strip()
            old = str(have.get(key) or '').strip()
            if not value or old == value:
                continue
            notes.append(f'{label}: {weapon_name(weapon)} {key} {old} -> {value}')
            have[key] = value
            at = text.find(weapon_name(weapon))
            if at >= 0:
                head, tail = text[:at], text[at:]
                pattern = r'(\]' + key + r'\[-\]\s*(?:\[[0-9A-Fa-f]{6}\])?)' + re.escape(old)
                text = head + re.sub(pattern, lambda m: m.group(1) + value, tail, count=1)
    obj['Description'] = text


def clean_state(state, stats):
    for key in GAME_STATE:
        state.pop(key, None)
    state['attachments'] = []
    state['holding'] = False
    for new, old in (('Wounds', 'W'), ('Move', 'M'), ('Save', 'SV')):
        if stats.get(new) is None and number(stats.get(old)) is not None:
            stats[new] = number(stats[old])
    return state


def prepare(slug, obj):
    """One object (or one of its states) without its script and game state."""
    for key in ('XmlUI', 'CustomUIAssets', 'AttachedVectorLines'):
        obj.pop(key, None)
    obj['Locked'] = False
    obj['Hands'] = False  # the Setup Area overlaps the Teal and Yellow hands
    state = json.loads(obj.get('LuaScriptState') or '{}') if (obj.get('LuaScriptState') or '').startswith('{') else {}
    if state.get('stats'):
        clean_state(state, state['stats'])
        align(slug, obj, state)
        state['uiAngle'] = 180  # sculpts face the enemy, the wound bar reads from behind
        state['wounds'] = state['stats'].get('Wounds') or 0
        obj['LuaScriptState'] = json.dumps(state, ensure_ascii=False, separators=(',', ':'))
        blocks = [re.search(r'-- START ' + b + r' --.*?-- END ' + b + r' --', obj['LuaScript'], re.S) for b in KEPT_BLOCKS]
        obj['LuaScript'] = '\n\n'.join([SCRIPT_MARK] + [b.group(0) for b in blocks if b])
        obj['Tags'] = sorted(set(obj.get('Tags') or []) | {'KTUIMini', 'KTUIMiniDatacard'})
        obj['MeasureMovement'] = True
    elif 'setLuaScript' in obj.get('LuaScript', ''):
        raise SystemExit(f'{slug}: {obj["Nickname"]} writes scripts and has no operative stats')
    for child in obj.get('ChildObjects') or []:
        child['LuaScript'] = child['LuaScriptState'] = child['XmlUI'] = ''
    for sub in (obj.get('States') or {}).values():
        prepare(slug, sub)
    return state


def base_inches(state):
    base = state.get('base') or {}
    return [round((base.get(k) or 32) / 25.4, 2) for k in ('x', 'z')]


def build(mod_path):
    mod = json.loads(Path(mod_path).read_text(encoding='utf-8'))
    mapping = json.loads((ROOT / 'tools/sets.json').read_text(encoding='utf-8'))
    teams = {}
    for bag in mod['ObjectStates']:
        if bag['Name'] != 'Custom_Model_Bag' or not bag.get('ContainedObjects'):
            continue
        entry = mapping.get(bag['GUID'])
        if not entry:
            raise SystemExit(f'New bag {bag["GUID"]} "{plain(bag["Nickname"])}": add it to tools/sets.json')
        models = []
        for obj in bag['ContainedObjects']:
            state = prepare(entry['team'], obj)
            weapons = [weapon_name(w) for w in (state.get('info') or {}).get('weapons') or []]
            weapons = list(dict.fromkeys(re.sub(r'\s*\([^)]*\)$', '', w) for w in weapons if w))
            models.append({'name': model_name(obj['Nickname']), 'gear': ', '.join(weapons),
                           'base': base_inches(state), 'operative': bool(state.get('stats')),
                           'wounds': state.get('wounds') or 0,
                           'json': json.dumps(obj, ensure_ascii=False, separators=(',', ':'))})
        models.sort(key=lambda m: (not m['operative'], m['name'].lower(), m['gear']))
        toughest = max(range(len(models)), key=lambda i: (models[i]['operative'], models[i]['wounds'], -i))
        for model in models:
            del model['wounds']
        teams.setdefault(entry['team'], []).append(
            {'name': entry['name'], 'guid': bag['GUID'], 'preview': toughest + 1, 'models': models})
    return teams


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    teams = build(args[0] if args else MOD)
    manifest = json.loads(fetch(EXTENDER + 'manifest.json'))
    script = '\n\n'.join(fetch(EXTENDER + manifest[part]['file'] + '?v=' + manifest[part]['version']) for part in ('model', 'move'))
    if 'setLuaScript' in script or 'KT_TOOLS' not in script:
        raise SystemExit('The published model script is not usable (writes scripts, or has no shared tools).')
    if re.search(r'7656119\d{10}|setLuaScript', json.dumps(teams)):
        raise SystemExit('A model still holds a Steam ID or a script writer.')
    out = {'model-script.lua': script}
    index = {'schema': 1, 'script': {'file': 'model-script.lua'}, 'teams': {}}
    index['script']['version'] = hashlib.sha256(script.encode()).hexdigest()[:12]
    for slug, sets in sorted(teams.items()):
        text = json.dumps({'team': slug, 'sets': sets}, ensure_ascii=False, separators=(',', ':'))
        out[f'teams/{slug}.json'] = text
        index['teams'][slug] = {'file': f'teams/{slug}.json', 'version': hashlib.sha256(text.encode()).hexdigest()[:12],
                                'sets': [{'name': s['name'], 'count': len(s['models'])} for s in sets]}
    out['index.json'] = json.dumps(index, ensure_ascii=False, indent=1)
    for name, text in out.items():
        path = ROOT / name
        old = path.read_text(encoding='utf-8') if path.exists() else None
        if old != text:
            print(('NEW ' if old is None else 'CHANGED ') + name)
            if '--dry-run' not in sys.argv:
                path.parent.mkdir(exist_ok=True)
                path.write_text(text, encoding='utf-8', newline='')
    print(len(teams), 'teams,', sum(len(s) for s in teams.values()), 'sets,',
          sum(len(x['models']) for s in teams.values() for x in s), 'models,',
          sum(len(t.encode()) for t in out.values()) // 1024, 'KB')
    print('\n'.join(notes))


main()
