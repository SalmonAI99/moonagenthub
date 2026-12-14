"""Docker integration check with a local OpenAI-compatible endpoint; no API key needed."""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import tempfile
from threading import Thread


class Stub(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.headers.get('Transfer-Encoding') == 'chunked':
            body = bytearray()
            while size := int(self.rfile.readline(), 16):
                body.extend(self.rfile.read(size))
                self.rfile.readline()
            self.rfile.readline()
        else:
            body = self.rfile.read(int(self.headers['Content-Length']))
        req = json.loads(body)
        prompt = req['messages'][-1]['content']
        assert prompt.startswith('You are a software maintenance agent')
        reply = 'DONE' if '$ echo ' in prompt else "```sh\necho 'Hello, MoonBit!' > greeting.txt\n```"
        assert self.path == '/v1/chat/completions'
        data = json.dumps({'choices': [{'index': 0, 'message': {'role': 'assistant', 'content': reply}}]}).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def run(*args):
    proc = subprocess.run(['moon', 'run', 'cmd/main', '--', *args], text=True, timeout=420, stdout=subprocess.PIPE)
    msg = proc.stdout
    print(msg)
    proc.check_returncode()
    return Path(msg.split('Report: ')[1].splitlines()[0]).parent


def smoke():
    job = run('compare', '--agent', 'oracle', '--agent', 'nop', '--dataset', 'examples/tasks', '-n', '4')
    assert json.loads((job / 'summary.json').read_text()) == dict(version=1, total=4, passed=2, failed=2, errors=0)
    job = run('compare', '--agent', 'oracle', '--agent', 'nop', '--dataset', 'examples/swe')
    results = [json.loads(p.read_text()) for p in (job / 'trials').glob('*/result.json')]
    assert {r['agent']: r['outcome']['score']['passed'] for r in results} == {'oracle': True, 'nop': False}
    job = run('rollout', '--agent', 'examples/agent', '--dataset', 'examples/tasks', '--samples', '2')
    records = [json.loads(line) for line in (job / 'rollouts.jsonl').read_text().splitlines()]
    assert len(records) == 4
    for rec in records:
        assert rec['result']['outcome']['score']['passed']
        assert [e['event']['type'] for e in rec['events']] == ['start', 'agent', 'end']
    def inspect(*args):
        return json.loads(subprocess.check_output(['./moonharbor', *args, '--json'], text=True))

    assert inspect('jobs')[0]['id'] == job.name
    report = inspect('show', job.name)
    assert len(report['trials']) == 4
    trial_id = records[0]['result']['id']
    assert inspect('trace', trial_id) == records[0]['events']
    # A normal executable needs no SDK, no model, and no communication protocol.
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / 'solve'
        exe.write_text('''#!/bin/sh
set -eu
test -s "$MOONHARBOR_INSTRUCTION"
echo once >> calls
echo 'Hello, MoonBit!' > greeting.txt
echo '{partial log' >&2
''')
        exe.chmod(0o755)
        job = run('run', '--agent', 'exec:' + str(exe), '--dataset', 'examples/tasks/greeting')
        trial = next((job / 'trials').iterdir())
        assert (trial / 'workspace/calls').read_text() == 'once\n'
        assert (trial / 'agent.stderr').read_text().strip() == '{partial log'
        assert json.loads((trial / 'result.json').read_text())['outcome']['score']['passed']
    with ThreadingHTTPServer(('127.0.0.1', 0), Stub) as stub:
        Thread(target=stub.serve_forever, daemon=True).start()
        os.environ.update(OPENAI_BASE_URL=f'http://127.0.0.1:{stub.server_port}/v1', OPENAI_API_KEY='local-test')
        job = run('run', '--agent', 'react', '--model', 'stub', '--dataset', 'examples/tasks/greeting', '--steps', '4', '--timeout', '15')
        assert json.loads((job / 'summary.json').read_text())['passed'] == 1
        job = run('run', '--agent', 'examples/moonagent', '--model', 'stub', '--dataset', 'examples/tasks/greeting')
        assert json.loads((job / 'summary.json').read_text())['passed'] == 1
        with tempfile.TemporaryDirectory() as hub:
            os.environ['MOONHARBOR_HUB'] = hub
            options = ['--model', 'stub', '--dataset', 'examples/tasks/greeting', '--steps', '6']
            job = run('publish', 'examples/moonagent', *options)
            assert json.loads((job / 'summary.json').read_text())['passed'] == 1
            release = json.loads(next(Path(hub).glob('*/release.json')).read_text())
            tag = 'hub:' + release['tag']
            subprocess.run(['./moonharbor', 'pull', tag], check=True)
            job = run('compare', '--agent', 'agents/mini-swe', '--agent', tag, *options)
            results = [json.loads(p.read_text()) for p in (job / 'trials').glob('*/result.json')]
            assert {r['image'] for r in results} == {'', release['image']}
            assert all(r['outcome']['score']['passed'] and r['outcome']['reason'] == 'finish' for r in results)
            assert {r['outcome']['steps'] for r in results} == {0, 2}
        stub.shutdown()
    # A single timeout must not abort the other trial or leak either workspace.
    with tempfile.TemporaryDirectory() as tmp:
        task = Path(tmp)
        (task / 'task.toml').write_text('version = 1\nimage = "ubuntu:24.04"\n')
        (task / 'instruction.md').write_text('Test timeout')
        (task / 'solution.sh').write_text('sleep 20')
        (task / 'verify.sh').write_text('exit 0')
        proc = subprocess.run(['moon', 'run', 'cmd/main', '--', 'compare', '--agent', 'oracle', '--agent', 'nop', '--dataset', tmp, '--timeout', '3'], capture_output=True, text=True, timeout=25)
        assert proc.returncode != 0
        job = Path(proc.stdout.split('Report: ')[1].splitlines()[0]).parent
        summary = json.loads((job / 'summary.json').read_text())
        assert summary['passed'] == 1 and summary['errors'] == 1, summary
        for trial in (job / 'trials').iterdir():
            assert not subprocess.check_output(['docker', 'ps', '-aq', '--filter', 'label=moonharbor.trial=' + trial.name])


if __name__ == '__main__':
    # The intentional timeout must never become the user's latest report.
    with tempfile.TemporaryDirectory(prefix='moonharbor-smoke-') as jobs:
        os.environ['MOONHARBOR_JOBS'] = jobs
        smoke()
