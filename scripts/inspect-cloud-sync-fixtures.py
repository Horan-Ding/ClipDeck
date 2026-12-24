#!/usr/bin/env python3
"""Read only known synthetic fixture rows in a normally running receiver's cache."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import sqlite3

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('database', type=Path)
parser.add_argument('seed_report', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
seed = json.loads(args.seed_report.read_text())

def binary(value):
    if value is None:
        return None
    data = bytes(value)
    # Core Data external-storage attributes prefix inline bytes with 0x01.
    if data[:1] == b'\x01':
        return data[1:]
    if data[:1] == b'\x02':
        name = data[1:].rstrip(b'\x00').decode('utf-8')
        if Path(name).name != name or name in ('', '.', '..'):
            raise ValueError('Unsafe external binary reference')
        return (args.database.parent / ('.' + args.database.stem + '_SUPPORT') / '_EXTERNAL_DATA' / name).read_bytes()
    return data

results = []
with sqlite3.connect(args.database.resolve().as_uri() + '?mode=ro', uri=True) as db:
    for expected in seed['records']:
        if 'fixture' not in expected:
            continue
        row = db.execute('SELECT ZPAYLOAD,ZTHUMBNAIL,ZPINNED,ZBOARDIDS,ZLABEL,ZSOURCEBUNDLEID FROM ZSTOREDCLIP WHERE ZID=?', (expected['id'],)).fetchone()
        assert row is not None, 'Fixture has not arrived'
        assert row[5] == 'dev.clipdeck.cloud-sync-probe'
        assert row[4].startswith('CloudSyncTest:' + seed['run'] + ':')
        payload = json.loads(binary(row[0]))
        representations = []
        digest = hashlib.sha256()
        for item in payload['items']:
            digest.update(b'item')
            for representation in sorted(item, key=lambda r: r['type']):
                data = base64.b64decode(representation['data'])
                kind = representation['type'].encode('utf-8')
                digest.update(str(len(kind)).encode() + b':' + kind)
                digest.update(str(len(data)).encode() + b':' + data)
                representations.append({'type': representation['type'], 'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()})
        assert digest.hexdigest() == expected['payloadFingerprint']
        assert sorted(representations, key=lambda r: r['type']) == sorted(expected['representations'], key=lambda r: r['type'])
        assert bool(row[2]) == expected['pinned']
        assert set(filter(None, (row[3] or '').split(','))) == set(expected['boardIDs'])
        if expected['fixture'] == 'image':
            thumbnail = binary(row[1])
            assert thumbnail is not None
            assert hashlib.sha256(thumbnail).hexdigest() == next(r['sha256'] for r in representations if r['type'] == 'public.png')
        results.append({'fixture': expected['fixture'], 'payloadMatches': True, 'collectionsMatch': True, 'representations': representations})
assert len(results) == 3
args.output.write_text(json.dumps({'run': seed['run'], 'passed': True, 'fixtures': results}, indent=2) + '\n')
print('Three fixture payloads, original PNG, thumbnail, HTML/RTF, pin and board match.')
