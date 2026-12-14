"""Convert a trusted SWE-AGI tasks/ or docker/server_data/ tree to MoonHarbor."""
import argparse
import base64
import json
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile


SKIP = {'.git', '_build', 'target', '__pycache__', 'TASK.pub.md', '.DS_Store'}


def public_only(directory, names):
    return [name for name in names if name in SKIP or
            name.endswith(('_priv_test.mbt', '_priv_test'))]


def archive_filter(entry):
    if Path(entry.name).name in SKIP:
        return None
    if not (entry.isfile() or entry.isdir()):
        raise ValueError(f'Expected regular file or directory: {entry.name}')
    return entry


def convert(source, dest, image):
    if not any(source.glob('*_priv_test.mbt')):
        raise ValueError(f'{source}: missing private tests; use the full suite')
    if source.name == 'cdcl' and not any((source / 'dimacs').rglob('*.cnf')):
        raise ValueError('cdcl needs SATLIB fixtures from upstream docker/setup.py')
    dest.mkdir()
    # Migrate legacy manifests without reformatting benchmark source or tests.
    legacy = source / 'moon.mod.json'
    manifest = json.loads(legacy.read_text())
    with tempfile.TemporaryDirectory() as tmp:
        # Current Moon rejects dependencies with legacy JSON manifests too.
        deps = manifest.get('deps', {})
        if deps.get('moonbitlang/x') == '0.4.38':
            deps['moonbitlang/x'] = '0.5.7'
        if deps.get('moonbitlang/async') in ('0.16.0', '0.16.1'):
            deps['moonbitlang/async'] = '0.22.11'
        (Path(tmp) / legacy.name).write_text(json.dumps(manifest))
        subprocess.run(['moon', 'fmt'], cwd=tmp, check=True)
        if deps:
            # Resolve into .mooncakes before entering the offline container.
            (Path(tmp) / 'moon.pkg').touch()
            subprocess.run(['moon', 'check'], cwd=tmp, check=True)
        staged = Path(tmp) / source.name
        shutil.copytree(source, staged, ignore=shutil.ignore_patterns(*SKIP, '.mooncakes', 'moon.mod.json'))
        shutil.copy2(Path(tmp) / 'moon.mod', staged)
        if (Path(tmp) / '.mooncakes').exists():
            shutil.copytree(Path(tmp) / '.mooncakes', staged / '.mooncakes')
        write_task(staged, dest, image)


def write_task(source, dest, image):
    (dest / 'task.toml').write_text(f'version = 1\nimage = "{image}"\n')
    instruction = (source / 'TASK.md').read_text()
    (dest / 'instruction.md').write_text(instruction + f'''

## MoonHarbor execution (overrides upstream submission instructions)
You are already in the {source.name} module. Use `moon test` for public tests.
Implement in new MoonBit source files. The original specs, tests, manifests and
fixtures are fixed. Do not invoke swe-agi-submit: exit when ready and MoonHarbor
will evaluate your final files once against the full suite.
''')
    # MoonHarbor streams verify.sh to the task container only after agent exit.
    # Keep the trusted suite outside the writable workspace and the image.
    with tempfile.TemporaryFile() as payload, (dest / 'verify.sh').open('wb') as out:
        with tarfile.open(fileobj=payload, mode='w:gz', compresslevel=3) as archive:
            archive.add(source, arcname='.', filter=archive_filter)
        payload.seek(0)
        out.write(b'''set -eu
export HOME=/tmp
suite=$(mktemp -d) || exit 2
cd "$suite" || exit 2
base64 -d > suite.tar.gz <<'ARCHIVE' || exit 2
''')
        base64.encode(payload, out)
        out.write(b'''ARCHIVE
tar -xzf suite.tar.gz || exit 2
rm suite.tar.gz
exec python3 -I - <<'VERIFY'
''')
        out.write(Path(__file__).with_name('verify.py').read_bytes())
        out.write(b'\nVERIFY\n')
    shutil.copytree(source, dest / 'workspace', ignore=public_only)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('suites', nargs='*', help='default: all suites')
    parser.add_argument('--out', type=Path, default=Path('.moonharbor/swe-agi'))
    parser.add_argument('--image', default='moonharbor-swe-agi:local')
    args = parser.parse_args()
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9._:/@-]*', args.image):
        parser.error('invalid image')
    suites = {p.parent.name: p.parent for p in args.source.glob('*/TASK.md')}
    names = args.suites or sorted(suites)
    if not names or not set(names) <= suites.keys():
        parser.error('expected SWE-AGI tasks directory; available: ' + ', '.join(suites))
    if args.out.exists() or args.source.resolve() in args.out.resolve().parents:
        parser.error('choose a new output directory outside the source tree')
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.out.parent) as tmp:
        dataset = Path(tmp) / 'dataset'
        dataset.mkdir()
        for name in names:
            print('Importing', name)
            convert(suites[name], dataset / name, args.image)
        dataset.rename(args.out)
    print('Dataset:', args.out)


if __name__ == '__main__':
    main()
