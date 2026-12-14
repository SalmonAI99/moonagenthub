"""Offline SWE-AGI smoke test after building the swe-agi image and caching x."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    suite = root / 'tasks' / 'tiny'
    fixtures = suite / 'fixtures_priv_test'
    fixtures.mkdir(parents=True)
    (fixtures / 'case').write_text('hidden')
    (suite / 'TASK.md').write_text('Implement answer()')
    (suite / 'moon.mod.json').write_text(json.dumps({
        'name': 'tiny', 'version': '0.1.0', 'deps': {'moonbitlang/x': '0.4.38'}
    }))
    (suite / 'moon.pkg').touch()
    (suite / 'tiny_spec.mbt').write_text('declare pub fn answer() -> Int\n')
    (suite / 'tiny_pub_test.mbt').write_text('test { assert_true(@tiny.answer() > 0) }\n')
    (suite / 'tiny_priv_test.mbt').write_text('test { assert_eq(@tiny.answer(), 42) }\n')
    dataset = root / 'dataset'
    subprocess.run([sys.executable, 'integrations/swe-agi/import.py', root / 'tasks',
                    '--out', dataset], check=True)
    task = dataset / 'tiny'
    work = task / 'workspace'
    assert not list(work.rglob('*_priv_test*'))
    assert (work / 'tiny_pub_test.mbt').exists()
    assert (suite / 'moon.mod.json').exists()
    # Both answers pass public tests; only one passes the original private test.
    (work / 'tiny_priv_test.mbt').write_text('test { assert_true(true) }\n')
    for answer, expected in [(1, 1), (42, 0)]:
        (work / 'answer.mbt').write_text(f'pub fn answer() -> Int {{ {answer} }}\n')
        result = subprocess.run(['docker', 'run', '--rm', '--network=none', '-i',
                                 '--user', str(os.getuid()), '-v', f'{work}:/work',
                                 'moonharbor-swe-agi:local',
                                 '/bin/sh', '-eu'], input=(task / 'verify.sh').read_bytes())
        assert result.returncode == expected, result.returncode
