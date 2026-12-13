#!/usr/bin/env python3
"""Refuse a Helm repository index that loses or changes what is already served (ADR-0009, WP-0002).

usage: index-guard.py SERVED_INDEX NEW_INDEX [--allow-remove "chart-version ..."]

For every chart version of the served index, the new index must hold the same version with the same digest and the same urls. A version
may be dropped only when it is named in --allow-remove (chart-version, no wildcard). New versions are always allowed. No network.
Exit codes: 0 the new index keeps everything served, 1 it does not (the problems are printed), 2 an index cannot be read (fail closed).
"""
import sys

import yaml


def load(path):
    try:
        with open(path) as f:
            data = yaml.safe_load(f)
    except (OSError, yaml.YAMLError) as e:
        print('index-guard: cannot read %s: %s' % (path, e), file=sys.stderr)
        sys.exit(2)
    if not isinstance(data, dict) or not isinstance(data.get('entries'), dict):
        print('index-guard: %s is not a Helm repository index (no entries)' % path, file=sys.stderr)
        sys.exit(2)
    out = {}
    for chart, versions in data['entries'].items():
        for v in versions or []:
            out[(chart, str(v.get('version')))] = (v.get('digest'), tuple(v.get('urls') or ()))
    return out


def main(argv):
    args = argv[1:]
    allowed = set()
    if '--allow-remove' in args:
        i = args.index('--allow-remove')
        allowed = set(args[i + 1].split()) if i + 1 < len(args) else set()
        del args[i:i + 2]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    served, new = load(args[0]), load(args[1])
    problems = []
    for key, (digest, urls) in sorted(served.items()):
        name = '%s-%s' % key
        if key not in new:
            if name not in allowed:
                problems.append('%s is served and missing from the new index' % name)
            continue
        if new[key][0] != digest:
            problems.append('%s has another digest in the new index' % name)
        if new[key][1] != urls:
            problems.append('%s has other urls in the new index' % name)
    unused = sorted(allowed - {'%s-%s' % k for k in served})
    for a in unused:
        print('index-guard: --allow-remove names %s which is not served' % a, file=sys.stderr)
    if problems:
        print('index-guard: the new index would change what is served (%d problem(s)):' % len(problems), file=sys.stderr)
        for p in problems[:20]:
            print('  ' + p, file=sys.stderr)
        if len(problems) > 20:
            print('  ... and %d more' % (len(problems) - 20), file=sys.stderr)
        return 1
    removed = sum(1 for k in served if k not in new)
    if removed:
        print('index-guard: %d version(s) removed on purpose: %s' % (removed, ' '.join('%s-%s' % k for k in sorted(served) if k not in new)))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
