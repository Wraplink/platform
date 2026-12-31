"""Aggregate sorted rows without storing row contents. Produce private reports."""
import hashlib
import json
from pathlib import Path
import sys


def fingerprint(stream):
    name = None
    for line in stream:
        table, row = line.rstrip(b'\n').split(b'|', 1)
        if not row:
            if name:
                print(name, count, h.hexdigest(), sep='\t')
            name, count, h = table.decode(), 0, hashlib.sha256()
        else:
            if name != table.decode():
                raise ValueError('missing table boundary')
            count += 1
            h.update(row + b'\n')
    if not name:
        raise ValueError('empty fingerprint')
    print(name, count, h.hexdigest(), sep='\t')


def report(out, status, apps):
    results = {'database': status, 'applications': apps}
    for key in ['schema.before','schema.after','backend.revision','database-images.txt',
                'application-images.txt','input.sha256','migration-plan.txt','failed-step']:
        if (out/key).exists():
            results[key] = (out/key).read_text().strip()
    for key in ['timings.tsv','before.rows','after.rows','rollback.rows']:
        if (out/key).exists():
            results[key] = [line.split('\t') for line in (out/key).read_text().splitlines()]
    (out/'report.json').write_text(json.dumps(results,indent=2)+'\n')
    (out/'report.md').write_text('# Private rehearsal evidence\n\n' +
        '\n'.join('## '+key+'\n\n    '+str(value).replace('\n','\n    ')+'\n'
                  for key,value in results.items() if not key.endswith('.rows')) +
        '\nSee report.json for table counts and fingerprints. Input provenance requires operator verification.\n')


if __name__ == '__main__':
    if sys.argv[1]=='hash':
        fingerprint(sys.stdin.buffer)
    else:
        report(Path(sys.argv[1]),*sys.argv[2:])
