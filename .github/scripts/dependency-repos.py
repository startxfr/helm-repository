#!/usr/bin/env python3
# Allows only an https:// or oci:// repository in the dependencies[] of a chart (a scheme allowlist): a package fetched over plain http
# can be replaced on the network, and an alias (@name, alias:) or a bare name is resolved through the local repositories.yaml of the
# builder, which may be http. Each charts/*/Chart.yaml and each
# charts/*/requirements.yaml (the dependencies file of an apiVersion v1 chart, which helm 3 still reads) is read with the
# YAML parser (PyYAML safe_load), so every spelling of a value is the one the parser gives: quoted or plain, a tag, an anchor, an escape,
# a block scalar, a key in quotes, a value on the next line. Refused: a file that does not parse (one document, a mapping, no
# duplicate key, no unhashable key), a dependencies that is not a list, an entry that is not a mapping, a repository that is not a string, and a
# repository that does not start with https:// or oci:// after strip(), in any case, and a dependency with no repository. A vendored chart under charts/<name>/charts/ is not read: it is a
# build artifact of helm dependency build (gitignored).
# Usage: dependency-repos.py [charts-dir]   (default: charts). Exit 0 when no finding, 1 with one line per finding (or a file that
# does not parse), 2 when no chart is found. The finding names the file and the index of the dependency, never a URL.
# Standard library and PyYAML only: the CI scripts run with python3 -I.
import glob
import os
import sys

import yaml


class StrictLoader(yaml.SafeLoader):
    """SafeLoader that refuses a mapping with a duplicate key: the parsers do not agree on which value wins."""


def _no_duplicate_keys(loader, node, deep=False):
    seen = set()
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(None, None, 'duplicate key %r' % (key,), key_node.start_mark)
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep)


StrictLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _no_duplicate_keys)


ALLOWED_SCHEMES = ('https://', 'oci://')


def allowed_repository(value):
    """True when a repository value starts with an allowed scheme (https:// or oci://), in any case, after the surrounding blanks are
    removed. Everything else is refused: http, file, a bare name, an alias (@name or alias:), an unknown scheme."""
    return value.strip().lower().startswith(ALLOWED_SCHEMES)


def findings(path):
    """[(index, reason)] for the dependencies[] of the chart at path. Raises ValueError when the file does not parse as one chart."""
    with open(path, encoding='utf-8') as f:
        try:
            data = yaml.load(f, Loader=StrictLoader)
        except yaml.YAMLError as e:
            raise ValueError('does not parse as YAML (%s)' % type(e).__name__)
        except TypeError as e:
            # an unhashable key (a sequence used as a key) reaches the duplicate-key check: refused, not a traceback
            raise ValueError('does not parse as YAML (an unhashable key)')
    if not isinstance(data, dict):
        raise ValueError('is not a mapping')
    if 'dependencies' not in data:
        return []
    deps = data['dependencies']
    if not isinstance(deps, list):
        return [(None, 'dependencies is not a list')]
    out = []
    for i, dep in enumerate(deps):
        if not isinstance(dep, dict):
            out.append((i, 'is not a mapping'))
            continue
        if 'repository' not in dep:
            out.append((i, 'has no repository (only https:// or oci:// is allowed)'))
            continue
        repo = dep['repository']
        if not isinstance(repo, str):
            out.append((i, 'repository is not a string'))
        elif not allowed_repository(repo):
            out.append((i, 'repository is not https:// or oci:// (an http, file, alias or bare name is refused)'))
    return out


def main(argv):
    root = argv[1] if len(argv) > 1 else 'charts'
    charts = sorted(glob.glob(os.path.join(root, '*', 'Chart.yaml')) + glob.glob(os.path.join(root, '*', 'requirements.yaml')))
    if not charts:
        print('no chart found under %s' % root)
        return 2
    bad = 0
    for path in charts:
        try:
            found = findings(path)
        except ValueError as e:
            print('FAIL %s: the chart %s' % (path, e))
            bad += 1
            continue
        for index, reason in found:
            where = 'dependencies' if index is None else 'dependencies[%d]' % index
            print('FAIL %s: %s %s' % (path, where, reason))
            bad += 1
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
