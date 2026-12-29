"""Builds the miniature library from the Workshop mod "Thundergrounds Kill Team Miniature Mode".

    python -I -X utf8 tools/build_library.py [path to the mod json] [--dry-run]

Every bag of models in the mod becomes a set of its team (tools/sets.json maps
bags to teams). The mod also has boxes that were built from this library (sets of
tools/extra and custom teams): they are left out, their source is here. Stats and same-named weapons are aligned with the team's
published datacards. Models are stored without their script: the picker inserts
model-script.lua when it spawns them. Prints what changed since the last build.

Sets from other mods lie in tools/extra (written by tools/import_extra.py).
Their stats, weapons and rules are often from an older edition, so they are
rebuilt from the published datacards.
"""
import difflib, hashlib, json, re, sys, unicodedata, urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))  # python -I leaves the script's folder out
import facing

ROOT = Path(__file__).resolve().parent.parent
MOD = Path(r'X:\SteamLibrary\steamapps\common\Tabletop Simulator\Tabletop Simulator_Data\Mods\Workshop\3739101318.json')
CARDS = 'https://raw.githubusercontent.com/Wen-Qualtu/kt-datacards/main/output/'
EXTENDER = CARDS + '_generic-tts-objects/scripts/ktui-extender/'
SCRIPT_MARK = '@KT_MODEL_SCRIPT@'
# Inquisitorial Agents take operatives from these teams.
EXTRA_CARDS = {'inquisitorial-agents': ['exaction-squad', 'death-korps', 'kasrkin', 'imperial-navy-breachers']}
# The mod spells these differently from the datacards.
ALIASES = {'elucia vayne': 'elucia vhane', 'locatr': 'lokatr', 'ventriloquar': 'ventrilokar',
           'fellork boy': 'fellgor warrior', 'tzaangor fighter': 'tzaangor warrior', 'mercutian': 'night lord heavy gunner',
           'sicarian ruststalker assassin': 'sicarian ruststalker warrior', 'skitarii vanguard shocktrooper': 'skitarii vanguard warrior',
           'sicarian infiltrator tracker': 'sicarian infiltrator warrior', 'raptor bp chainsword': 'murderwing raptor',
           'raptor pp chainsword': 'murderwing raptor', 'rune prist': 'wolf scout rune priest skjald',
           'communications specialist pathfinder': 'comms specialist pathfinder'}
# Weapons of models whose mod lists the wrong ones.
CARRIED = {('hunter-clade', 'Skitarii Ranger Alpha (Phosphor Pistol)'): ['Phosphor blast pistol', 'Arc maul']}
# Operatives without a published datacard whose Move is out of date in some mods.
MOVES = {('hand-of-the-archon', 6): 7}
# Published datacard values that look like extraction errors: keep the mod's.
KEEP = {('ratlings', 'ratling bomber', 'Wounds')}
# Shields that change the Save stat of the operative carrying them.
SHIELDS = {'slabshield': 3, 'dominator maul assault shield': 3, 'tzaangor blade shield': 4}
# A kill team can include these operatives only once: further models with the
# same look and weapons are left out. Others, such as troopers, keep their copies.
ONCE = {('brood-brothers', 'brood brother vox operator'), ('death-korps', 'death korps veteran'),
        ('deathwatch', 'blademaster veteran'), ('mandrakes', 'mandrake nightfiend'), ('nemesis-claw', 'visionary'),
        ('warpcoven', 'sorcerer of destiny')}
# Script blocks of a model that are kept next to the standard script.
KEPT_BLOCKS = ('KT_MODEL_FACING',)
# Fields of a saved state that belong to a past game, not to the model.
GAME_STATE = ('owner', 'savePos', 'order', 'ready', 'move_action', 'display_arrows')

# Give a model a weapon of a kind (ranged, melee) its tooltip does not name.
add_missing = True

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
        for key in (norm(text), norm(re.sub(r'\s(w/|with |LC$|\().*$', '', text or '')), norm(re.sub(r'\sL[CR]$', '', text or ''))):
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


def base_weapon(name):
    return re.sub(r'\band |(?<=[a-z])\d$', '', norm(re.sub(r'\s*\([^)]*\)', '', plain(name))))


def refresh(slug, obj, state):
    """Rebuild stats, weapons, rules and the tooltip from the published datacard."""
    label = f'{slug}: {model_name(obj["Nickname"])}'
    card = find_card(slug, {}, obj['Nickname']) or find_card(slug, state, obj['Nickname'])
    if not card:
        notes.append(f'{label}: NO DATACARD, left as in the mod')
        old = state['stats'].get('Move')
        if (slug, old) in MOVES:
            state['stats']['Move'] = MOVES[slug, old]
            obj['Description'] = re.sub(r'(\]MOVE\[-\]\s*(?:\[[0-9A-Fa-f]{6}\])?)\d+', lambda m: m.group(1) + str(MOVES[slug, old]), obj['Description'], count=1)
            notes.append(f'{label}: Move {old} -> {MOVES[slug, old]}')
        return
    card.setdefault('weapons', [])
    if plain(obj['Nickname']) == plain(obj['Nickname']).lower():
        obj['Nickname'] = re.sub(re.escape(model_name(obj['Nickname'])) + '$', card['name'].title(), obj['Nickname'])
    for weapon in card['weapons']:  # footnote marks
        weapon['name'] = re.sub(r'(?<=[a-z)])\d$', '', weapon['name'])
    # The tooltip names the weapons the sculpt carries.
    carried = [m.group(1) for m in re.finditer(r'^\s*\[[0-9A-Fa-f]{6}\][MR]\[-\]\s*(.+)', obj.get('Description', ''), re.M)]
    carried += [weapon_name(w) for w in (state.get('info') or {}).get('weapons') or []] if not carried else []
    carried = carried or (state.get('info') or {}).get('upgrades') or []
    carried = CARRIED.get((slug, model_name(obj['Nickname'])), carried)
    wanted = list(dict.fromkeys(filter(None, map(base_weapon, carried))))
    names = list(dict.fromkeys(base_weapon(w['name']) for w in card['weapons']))
    chosen = set()
    for name in wanted:
        # Old names carry the firing mode ("plasma gun standard") or half of a pair of weapons.
        close = [name] if name in names else sorted((n for n in names if f'{name} '.startswith(f'{n} ') or f'{n} '.startswith(f'{name} ')), key=len)[-1:]
        close = close or difflib.get_close_matches(name, names, 1, 0.75)
        if close:
            chosen.add(close[0])
        else:
            notes.append(f'{label}: weapon "{name}" is not on the datacard ({", ".join(names)})')
    melee = {base_weapon(w['name']) for w in card['weapons'] if w['type'] == 'melee'}
    for kind in ('ranged', 'melee'):
        same = {base_weapon(w['name']) for w in card['weapons'] if w['type'] == kind}
        if add_missing and same and not same & chosen and (not chosen or (len(same) == 1 and (kind == 'melee' or len(melee) < 2))):
            chosen |= same
            notes.append(f'{label}: added {", ".join(sorted(same))}')
    weapons = [w for w in card['weapons'] if base_weapon(w['name']) in chosen]
    stats = {key: number(card['stats'].get(key)) for key in ('APL', 'Move', 'Save', 'Wounds')}
    stats['Save'] = min([stats['Save'] or 9] + [SHIELDS[name] for name in chosen if name in SHIELDS])
    for key, value in stats.items():
        old = state['stats'].get(key)
        if value is None or (slug, norm(card['name']), key) in KEEP:
            stats[key] = old
        elif old != value:
            notes.append(f'{label}: {key} {old} -> {value}')
    keywords = list(dict.fromkeys(['Operative'] + [k.strip() for k in card.get('keywords') or []]))
    info = state.setdefault('info', {})
    abilities = [{'name': a['name'], 'text': a['text']} for a in card.get('abilities') or []]
    actions = [{'name': a['name'], 'text': a['text']} for a in card.get('actions') or []]
    info.update({'abilities': abilities, 'actions': actions, 'psychic': [], 'special': [], 'categories': keywords,
                 'name': model_name(obj['Nickname']), 'modelType': card['name'].title(),
                 'rules': {k: v for w in weapons for k, v in (w.get('weapon_rules') or {}).items()},
                 'stats': {'APL': str(stats['APL']), 'Move': f'{stats["Move"]}"', 'Save': f'{stats["Save"]}+', 'Wounds': str(stats['Wounds'])},
                 'upgrades': [w['name'] for w in weapons],
                 'weapons': [{'name': f'({"R" if w["type"] == "ranged" else "M"}) {w["name"]}',
                              'stats': {k: str((w.get('stats') or {}).get(k) or '-') for k in ('ATK', 'HIT', 'DMG', 'WR')}} for w in weapons]})
    state['stats'], state['name'] = stats, card['name'].title()
    state.setdefault('modelid', norm(f'{slug} {card["name"]}').replace(' ', '-'))
    state.setdefault('uiHeight', 2)
    for key in ('hiddenRoles', 'roles', 'items'):
        state.setdefault(key, [])
    lines = [card['name'].title(),
             f'[D36B3E][[84E680]APL[-] [ffffff]{stats["APL"]}[-]] [[84E680]MOVE[-] [ffffff]{stats["Move"]}"[-]]',
             f'[[84E680]SAVE[-] [ffffff]{stats["Save"]}+[-]] [[84E680]WOUNDS[-] [ffffff]{stats["Wounds"]}[-]][-]',
             f'[C5C5C5]{", ".join(keywords)}[-]', '[31B32B]Weapons[-]']
    for weapon in info['weapons']:
        kind, name, have = weapon['name'][1], weapon['name'][4:], weapon['stats']
        lines += [f'[{"1E87FF" if kind == "R" else "F4641D"}]{kind}[-] {name}',
                  f'[84E680]ATK[-] {have["ATK"]} [84E680]HIT[-] {have["HIT"]} [84E680]DMG[-] {have["DMG"]}']
        lines += [f'[84E680]WR[-]: {have["WR"]}'] if have['WR'] != '-' else []
        lines.append('')
    lines[-1] = '---'
    if abilities:
        lines += ['[31B32B]Abilities[-]'] + [f'- [EF8450]{a["name"]}[-]' for a in abilities]
    if actions:
        lines += ['[31B32B]Actions[-]'] + [f'- [D46D6C]{a["name"]}[-]' for a in actions]
    obj['Description'] = '\n'.join(lines)
    full = '{%d/%d}' % (stats['Wounds'], stats['Wounds'])
    obj['Nickname'] = re.sub(r'\{\d+/\d+\}', full, obj['Nickname']) if '{' in obj['Nickname'] else f'{full} {plain(obj["Nickname"])}'
    obj['Tags'] = sorted(set(keywords) | {state['modelid']})
    size = [int(n) for n in re.findall(r'\d+', str(card.get('base_size') or ''))]
    have = [state['base'].get('x'), state['base'].get('z')]
    if size and max(abs(a - b) for a, b in zip(sorted(have), sorted((size * 2)[:2]))) > 1:
        notes.append(f'{label}: base {have}, datacard {card["base_size"]}')


def clean_state(state, stats):
    for key in GAME_STATE:
        state.pop(key, None)
    state['attachments'] = []
    state['holding'] = False
    for new, old in (('Wounds', 'W'), ('Move', 'M'), ('Save', 'SV')):
        if stats.get(new) is None and number(stats.get(old)) is not None:
            stats[new] = number(stats[old])
    return state


def prepare(slug, obj, extra=False):
    """One object (or one of its states) without its script and game state."""
    for key in ('XmlUI', 'CustomUIAssets', 'AttachedVectorLines'):
        obj.pop(key, None)
    mesh = obj.get('CustomMesh') or {}
    if 'pastebin.com' in (mesh.get('ColliderURL') or ''):  # not a file host the game can rely on
        mesh['ColliderURL'] = mesh['MeshURL']
    obj['Locked'] = False
    obj['Hands'] = False  # the Setup Area overlaps the Teal and Yellow hands
    state = json.loads(obj.get('LuaScriptState') or '{}') if (obj.get('LuaScriptState') or '').startswith('{') else {}
    if state.get('stats'):
        clean_state(state, state['stats'])
        (refresh if extra else align)(slug, obj, state)
        state['uiAngle'] = facing.ui_angle(obj)  # the wound bar reads from behind the sculpt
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
        prepare(slug, sub, extra)
    return state


def look(obj):
    """The meshes and pictures of an object, to tell copies from other sculpts."""
    parts = [obj.get(kind) or {} for kind in ('CustomMesh', 'CustomAssetbundle', 'CustomImage')]
    links = [str(part.get(key) or '') for part in parts for key in ('MeshURL', 'DiffuseURL', 'AssetbundleURL', 'ImageURL')]
    return tuple(re.sub(r'^https?://[^/]+', '', link) for link in links) + tuple(look(c) for c in obj.get('ChildObjects') or [])


def base_inches(state):
    base = state.get('base') or {}
    return [round((base.get(k) or 32) / 25.4, 2) for k in ('x', 'z')]


def generated_boxes(names):
    """GUIDs of the mod's boxes built from this library. The table builder takes the
    first six digits of md5('box' + team + set + n), n counting up from 0."""
    return {hashlib.md5(f'box{team}{name}{n}'.encode()).hexdigest()[:6] for team, name in names for n in range(5)}


def library_sets():
    extra = [json.loads(p.read_text(encoding='utf-8')) for p in (ROOT / 'tools/extra').glob('*.json')]
    names = {(entry['team'], entry['name']) for entry in extra}
    for path in (ROOT / 'custom').glob('*-models.json'):
        names |= {(path.name[:-len('-models.json')], s['name']) for s in json.loads(path.read_text(encoding='utf-8'))['sets']}
    return names


def build(mod_path):
    mod = json.loads(Path(mod_path).read_text(encoding='utf-8'))
    mapping = json.loads((ROOT / 'tools/sets.json').read_text(encoding='utf-8'))
    generated = generated_boxes(library_sets())
    teams = {}

    def add(team, name, key, objects, extra=False):
        models, seen = [], set()
        for obj in objects:
            state = prepare(team, obj, extra)
            weapons = [weapon_name(w) for w in (state.get('info') or {}).get('weapons') or []]
            weapons = list(dict.fromkeys(re.sub(r'\s*\([^)]*\)$', '', w) for w in weapons if w))
            copy = (re.sub(r'\s*\(.*\)$', '', model_name(obj['Nickname'])), tuple(weapons), look(obj))
            if copy in seen and (team, norm(copy[0])) in ONCE:
                notes.append(f'{team}: {copy[0]}: left out a second copy')
                continue
            seen.add(copy)
            models.append({'name': model_name(obj['Nickname']), 'gear': ', '.join(weapons),
                           'base': base_inches(state), 'operative': bool(state.get('stats')),
                           'wounds': state.get('wounds') or 0,
                           'json': json.dumps(obj, ensure_ascii=False, separators=(',', ':'))})
        models.sort(key=lambda m: (not m['operative'], m['name'].lower(), m['gear']))
        toughest = max(range(len(models)), key=lambda i: (models[i]['operative'], models[i]['wounds'], -i))
        for model in models:
            del model['wounds']
        teams.setdefault(team, []).append({'name': name, 'guid': key, 'preview': toughest + 1, 'models': models})

    for bag in mod['ObjectStates']:
        if bag['Name'] != 'Custom_Model_Bag' or not bag.get('ContainedObjects'):
            continue
        entry = mapping.get(bag['GUID'])
        if not entry and bag['GUID'] in generated:
            continue
        if not entry:
            raise SystemExit(f'New bag {bag["GUID"]} "{plain(bag["Nickname"])}": add it to tools/sets.json')
        add(entry['team'], entry['name'], bag['GUID'], bag['ContainedObjects'])
    for path in sorted((ROOT / 'tools/extra').glob('*.json')):
        # The old address of the Steam file server no longer answers.
        text = re.sub(r'https?://cloud-3\.steamusercontent\.com', 'https://steamusercontent-a.akamaihd.net', path.read_text(encoding='utf-8'))
        entry = json.loads(text)
        add(entry['team'], entry['name'], path.stem, entry['objects'], True)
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


if __name__ == '__main__':
    main()
