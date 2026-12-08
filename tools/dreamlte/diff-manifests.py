#!/usr/bin/env python3
"""Write a flash-chunks manifest with only the chunks that changed.

  diff-manifests.py BASE.json NEW.json OUT.json

BASE is the chunk-manifest of the synced image, NEW of the edited image. The
output contains the NEW sha/zero for every chunk whose hash differs, so
flash-chunks.ps1 writes just those and verifies them in place.
"""
import json
import sys

base = json.load(open(sys.argv[1]))
new = json.load(open(sys.argv[2]))
out = sys.argv[3]
if base['chunk_mib'] != new['chunk_mib'] or len(base['chunks']) != len(new['chunks']):
    raise SystemExit('manifests do not describe the same image layout')

changed = []
for a, b in zip(base['chunks'], new['chunks']):
    if a['sha'] != b['sha'] or bool(a['zero']) != bool(b['zero']):
        changed.append(b)

json.dump({'image': new.get('image'), 'chunk_mib': new['chunk_mib'],
           'chunks': changed, 'zero_sha': new['zero_sha']}, open(out, 'w'))
print('%d of %d chunks changed (%.1f MiB) -> %s' % (
    len(changed), len(new['chunks']),
    len(changed) * new['chunk_mib'], out))
