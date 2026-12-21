#!/usr/bin/env python3
"""Fake aws and curl for tests/release/immutable-publication.sh: a bucket that is a directory ($FAKE_S3_DIR/<bucket>/<key>), no network.

Called as `fake-s3.py aws ...` and `fake-s3.py curl ...` by the two wrappers of the test PATH. Every aws call is appended to $FAKE_AWS_LOG. Switches (environment):
  FAKE_S3_NO_CHECKSUM=1  head-object returns no ChecksumSHA256 (an object uploaded in several parts)
  FAKE_S3_COMPOSITE=1    head-object returns a composite ChecksumSHA256 ("<base64>-2", what S3 holds for a multipart upload) that is not the SHA-256 of the file
  FAKE_S3_MULTIPART=1    the ETag of every object looks like a multipart one (md5-2)
  FAKE_S3_HEAD_STATUS=403  head-object fails with that status instead of answering
  FAKE_CURL_CODE=500     curl answers that HTTP status whatever the URL
  FAKE_SERVED=<dir>      files served as <url path> by curl (the served indexes); a missing file is a 404
  FAKE_S3_PUT_FAIL=<text> a put-object whose key contains that text is refused (InternalError)
"""
import base64
import hashlib
import os
import shutil
import sys

ROOT = os.environ.get('FAKE_S3_DIR', '/nonexistent')
LOG = os.environ.get('FAKE_AWS_LOG')


def bucket_path(bucket, key):
    return os.path.join(ROOT, bucket, key)


def md5(path):
    return hashlib.md5(open(path, 'rb').read()).hexdigest()


def sha256_b64(path):
    return base64.b64encode(hashlib.sha256(open(path, 'rb').read()).digest()).decode()


def arg(args, name, default=None):
    return args[args.index(name) + 1] if name in args else default


def all_keys(bucket):
    base = os.path.join(ROOT, bucket)
    for d, _, files in os.walk(base):
        for f in files:
            full = os.path.join(d, f)
            if not full.endswith('.sha256'):
                yield os.path.relpath(full, base)


def aws(argv):
    if LOG:
        with open(LOG, 'a') as f:
            f.write('aws ' + ' '.join(argv) + '\n')
    args = list(argv)
    if args[:1] == ['--profile']:
        args = args[2:]
    if args[:2] == ['s3', 'ls']:
        return 0
    if args[:2] == ['s3api', 'head-object']:
        bucket, key = arg(args, '--bucket'), arg(args, '--key')
        status = os.environ.get('FAKE_S3_HEAD_STATUS')
        if status:
            print('An error occurred (%s) when calling the HeadObject operation: Forbidden' % status, file=sys.stderr)
            return 254
        p = bucket_path(bucket, key)
        if not os.path.isfile(p):
            print('An error occurred (404) when calling the HeadObject operation: Not Found', file=sys.stderr)
            return 254
        etag = md5(p) + ('-2' if os.environ.get('FAKE_S3_MULTIPART') else '')
        out = '{"ContentLength": %d, "ETag": "\\"%s\\""' % (os.path.getsize(p), etag)
        if not os.environ.get('FAKE_S3_NO_CHECKSUM') and os.path.exists(p + '.sha256'):
            out += ', "ChecksumSHA256": "%s%s"' % (open(p + '.sha256').read().strip() if not os.environ.get('FAKE_S3_COMPOSITE') else base64.b64encode(hashlib.sha256(b'parts').digest()).decode(), '-2' if os.environ.get('FAKE_S3_COMPOSITE') else '')
        print(out + '}')
        return 0
    if args[:2] == ['s3api', 'put-object']:
        bucket, key, body = arg(args, '--bucket'), arg(args, '--key'), arg(args, '--body')
        if os.environ.get('FAKE_S3_PUT_FAIL') and os.environ['FAKE_S3_PUT_FAIL'] in key:
            print('An error occurred (InternalError) when calling the PutObject operation: test switch FAKE_S3_PUT_FAIL', file=sys.stderr)
            return 254
        p = bucket_path(bucket, key)
        if '--if-none-match' in args and os.path.exists(p):
            print('An error occurred (PreconditionFailed) when calling the PutObject operation: At least one of the pre-conditions you specified did not hold', file=sys.stderr)
            return 254
        os.makedirs(os.path.dirname(p), exist_ok=True)
        shutil.copyfile(body, p)
        open(p + '.sha256', 'w').write(sha256_b64(p))
        return 0
    if args[:2] == ['s3api', 'list-objects-v2']:
        bucket, prefix, query = arg(args, '--bucket'), arg(args, '--prefix', ''), arg(args, '--query', '')
        keys = sorted(k for k in all_keys(bucket) if k.startswith(prefix))
        if not keys:
            print('None')
        elif 'Size' in query:
            for k in keys:
                p = bucket_path(bucket, k)
                print('%s\t%d\t"%s"' % (k, os.path.getsize(p), md5(p) + ('-2' if os.environ.get('FAKE_S3_MULTIPART') else '')))
        else:
            print('\t'.join(keys))
        return 0
    if args[:2] == ['s3', 'sync']:
        src, dst = args[2], args[3]
        excludes = [args[i + 1] for i, a in enumerate(args) if a == '--exclude']
        bucket, _, prefix = dst[len('s3://'):].partition('/')
        for d, _, files in os.walk(src):
            for f in files:
                if any(f.endswith(e[1:]) for e in excludes):
                    continue
                rel = os.path.relpath(os.path.join(d, f), src)
                target = bucket_path(bucket, os.path.join(prefix, rel))
                os.makedirs(os.path.dirname(target), exist_ok=True)
                shutil.copyfile(os.path.join(d, f), target)
        if '--delete' in args:
            for k in list(all_keys(bucket)):
                if k.startswith(prefix) and not os.path.exists(os.path.join(src, os.path.relpath(k, prefix))):
                    os.remove(bucket_path(bucket, k))
        return 0
    if args[:2] == ['s3', 'cp']:
        src, dst = args[2], args[3]
        if dst.startswith('s3://'):
            bucket, _, key = dst[len('s3://'):].partition('/')
            p = bucket_path(bucket, key)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            shutil.copyfile(src, p)
        return 0
    if args[:2] == ['s3', 'rm']:
        bucket, _, key = args[2][len('s3://'):].partition('/')
        p = bucket_path(bucket, key)
        if os.path.exists(p):
            os.remove(p)
        return 0
    print('fake aws: unsupported call: %s' % ' '.join(args), file=sys.stderr)
    return 99


def curl(argv):
    if os.environ.get('FAKE_CURL_LOG'):
        with open(os.environ['FAKE_CURL_LOG'], 'a') as f:
            f.write('curl ' + ' '.join(argv) + '\n')
    out_file, write_out, url, fail = None, None, None, False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == '-o':
            out_file = argv[i + 1]
            i += 1
        elif a == '-w':
            write_out = argv[i + 1]
            i += 1
        elif a in ('--proto', '--tlsv1.2', '--max-time'):
            i += 1 if a != '--tlsv1.2' else 0
        elif a.startswith('-') and not a.startswith('--') and 'f' in a:
            fail = True
        elif not a.startswith('-'):
            url = a
        i += 1
    path = url.split('://', 1)[1].split('/', 1)[1] if url and '://' in url else ''
    served = os.environ.get('FAKE_SERVED')
    bucket = os.environ.get('HELM_REPO_AWSBUCKET', 'sx-helm-repository-prod')
    code = 404
    src = None
    if served and os.path.isfile(os.path.join(served, path)):
        src, code = os.path.join(served, path), 200
    elif os.path.isfile(bucket_path(bucket, path)):
        src, code = bucket_path(bucket, path), 200
    if os.environ.get('FAKE_CURL_CODE'):
        code, src = int(os.environ['FAKE_CURL_CODE']), None
    if src and out_file:
        shutil.copyfile(src, out_file)
    elif out_file:
        open(out_file, 'w').close()
    if write_out:
        sys.stdout.write(write_out.replace('%{http_code}', str(code)))
    return 22 if (fail and code >= 400) else 0


if __name__ == '__main__':
    # fake-s3.py aws ... | fake-s3.py curl ...
    sys.exit(curl(sys.argv[2:]) if sys.argv[1] == 'curl' else aws(sys.argv[2:]))
