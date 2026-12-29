"""Which way a sculpt faces. Its wound bar must read for a player standing behind it.

facing.json holds the uiAngle for each sculpt, keyed by facing_key(). The angles were
set by eye from pictures of every sculpt, because authors orient their sculpts differently:
0 = the sculpt looks along its +z, 90 = -x, 180 = -z, 270 = +x."""
import hashlib, json, re
from pathlib import Path

ANGLES = json.loads(Path(__file__).with_name('facing.json').read_text(encoding='utf-8'))


def facing_key(obj):
    parts = []

    def add(o, depth):
        mesh = (o.get('CustomMesh') or {}).get('MeshURL') or (o.get('CustomAssetbundle') or {}).get('AssetbundleURL') or ''
        turn = round(((o.get('Transform') or {}).get('rotY') or 0) / 5) * 5 % 360 if depth else 0
        parts.append([depth, re.sub(r'^https?://[^/]+', '', mesh), int(turn)])
        for child in o.get('ChildObjects') or []:
            add(child, depth + 1)
    add(obj, 0)
    return hashlib.md5(json.dumps(parts).encode()).hexdigest()[:10]


def ui_angle(obj, default=180):
    return ANGLES.get(facing_key(obj), default)
