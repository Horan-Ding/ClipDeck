#!/usr/bin/env python3
"""Read-only upgrade diagnostics: emit identities and digests, never clipboard text."""
import argparse
import hashlib
import json
from pathlib import Path
import sqlite3

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('directory', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
database = args.directory / 'Clips.sqlite'

def digest(data):
    return hashlib.sha256(data).hexdigest()

def binary(value, external):
    if value is None:
        return None
    data = bytes(value)
    if external and data[:1] == b'\x01':
        data = data[1:]
    elif external and data[:1] == b'\x02':
        name = data[1:].rstrip(b'\0').decode('utf-8')
        if Path(name).name != name or name in ('', '.', '..'):
            raise ValueError('Invalid external data reference')
        data = (database.parent / ('.' + database.stem + '_SUPPORT') / '_EXTERNAL_DATA' / name).read_bytes()
    return digest(data)

result = {'clips': {}, 'boards': {}}
with sqlite3.connect(database.resolve().as_uri() + '?mode=ro', uri=True) as db:
    db.row_factory = sqlite3.Row
    for row in db.execute('SELECT * FROM ZSTOREDCLIP'):
        values = {k: row[k] for k in row.keys() if k not in ('Z_PK', 'Z_ENT', 'Z_OPT')}
        for key in ('ZPAYLOAD', 'ZTHUMBNAIL', 'ZTEXTREGIONS', 'ZBOARDORDER'):
            values[key] = binary(values.get(key), key != 'ZBOARDORDER')
        result['clips'][row['ZID']] = {'fingerprint': row['ZFINGERPRINT'], 'kind': row['ZKIND'],
                                     'payload': values.get('ZPAYLOAD'), 'thumbnail': values.get('ZTHUMBNAIL'),
                                     'attributes': digest(json.dumps(values, sort_keys=True, ensure_ascii=False).encode())}
    for row in db.execute('SELECT * FROM ZSTOREDBOARD'):
        values = {k: row[k] for k in row.keys() if k not in ('Z_PK', 'Z_ENT', 'Z_OPT')}
        result['boards'][row['ZID']] = digest(json.dumps(values, sort_keys=True, ensure_ascii=False).encode())
args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
print('Integrity metadata saved:', len(result['clips']), 'clips,', len(result['boards']), 'boards')
