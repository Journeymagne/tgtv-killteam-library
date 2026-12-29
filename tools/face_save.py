"""python face_save.py save.json new_save.json
Turns the wound bars of all figures in a TTS save so that they read from behind the figure."""
import collections, json, re, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import facing

count = collections.Counter()


def turn(obj):
    state = obj.get('LuaScriptState') or ''
    if '"uiAngle"' in state:
        angle = facing.ui_angle(obj, None)
        if angle is None:
            count['unknown sculpt, left as is'] += 1
            print('unknown:', obj.get('GUID'), obj.get('Nickname'))
        else:
            old = round(json.loads(state)['uiAngle'])
            obj['LuaScriptState'] = re.sub(r'"uiAngle":\s*-?[\d.eE+-]+', f'"uiAngle":{angle}', state, count=1)
            count[f'{old} -> {angle}'] += 1
    for child in list((obj.get('States') or {}).values()) + (obj.get('ContainedObjects') or []):
        turn(child)


save = json.loads(Path(sys.argv[1]).read_text(encoding='utf-8-sig'))
for item in save['ObjectStates']:
    turn(item)
Path(sys.argv[2]).write_text(json.dumps(save, ensure_ascii=False, indent=2), encoding='utf-8', newline='\n')
print(dict(count))
