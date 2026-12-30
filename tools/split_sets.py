"""Build single-set downloads from existing team files without fetching models."""
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def catalog(folder, slug, sets, out):
    """Keep the original file for old tables and reuse it for single-set teams."""
    choices = []
    for number, item in enumerate(sets, 1):
        choice = {'name': item['name'], 'count': len(item['models'])}
        if len(sets) > 1:
            file = f'{folder}/sets/{slug}-{number}.json'
            text = json.dumps({'sets': [item]}, ensure_ascii=False, separators=(',', ':'))
            out[file] = text
            choice.update(file=file, version=hashlib.sha256(text.encode()).hexdigest()[:12])
        choices.append(choice)
    return choices


def write_files(out, folder, dry_run=False):
    for name, text in out.items():
        path = ROOT / name
        if path.exists() and path.read_bytes() == text.encode():
            continue
        print(('CHANGED ' if path.exists() else 'NEW ') + name)
        if not dry_run:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding='utf-8', newline='')
    # Only this directory contains derived set files. A team may lose a set.
    for path in (ROOT / folder / 'sets').glob('*.json'):
        if re.fullmatch(r'[a-z0-9-]+-[1-9][0-9]*\.json', path.name) and path.relative_to(ROOT).as_posix() not in out:
            print('OBSOLETE', path.name)
            if not dry_run:
                path.unlink()


def refresh(custom=False, dry_run=False):
    folder = 'custom' if custom else 'teams'
    name = 'custom/index.json' if custom else 'index.json'
    index = json.loads((ROOT / name).read_bytes())
    teams = index['teams']
    if custom:
        teams = {row['id']: row['models'] for row in teams if row.get('models')}
    out = {}
    for slug, entry in teams.items():
        sets = json.loads((ROOT / entry['file']).read_bytes())['sets']
        entry['sets'] = catalog(folder, slug, sets, out)
    out[name] = json.dumps(index, ensure_ascii=False, indent=1) + ('\n' if custom else '')
    write_files(out, folder, dry_run)


if __name__ == '__main__':
    if '--custom' not in sys.argv:
        refresh(dry_run='--dry-run' in sys.argv)
    refresh(custom=True, dry_run='--dry-run' in sys.argv)
