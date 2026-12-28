#!/usr/bin/env python3
# Lists the dependencies of a Chart.yaml as "name<TAB>repository" lines (DL3): the repositories that helm does not manage, and the "could not be
# updated" check of a refresh. Read only, no network. A file that cannot be read or parsed lists nothing: the verification of the vendored set
# (vendor-verify.py) refuses such a chart. Usage: python3 -I dependency-repos.py CHART_YAML
import re
import sys

import yaml

LOADER = getattr(yaml, 'CSafeLoader', yaml.SafeLoader)
MAX_YAML = 1 << 20
CONTROL = re.compile(r'[\x00-\x1f\x7f]')


def main(argv):
    if len(argv) != 2:
        print('usage: dependency-repos.py CHART_YAML', file=sys.stderr)
        return 2
    try:
        with open(argv[1], 'rb') as handle:
            data = handle.read(MAX_YAML + 1)
        if len(data) > MAX_YAML:
            return 0
        chart = yaml.load(data, Loader=LOADER)
    except (OSError, yaml.YAMLError):
        return 0
    deps = chart.get('dependencies') if isinstance(chart, dict) else None
    if not isinstance(deps, list):
        return 0
    for dep in deps:
        if not isinstance(dep, dict):
            continue
        name, url = dep.get('name'), dep.get('repository')
        if not (isinstance(name, str) and isinstance(url, str)) or not url:
            continue
        if CONTROL.search(name) or CONTROL.search(url):
            print('dependency-repos: a dependency name or repository has a control character: skipped', file=sys.stderr)
            continue
        print('%s\t%s' % (name, url))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
