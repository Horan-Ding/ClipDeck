#!/usr/bin/env python3
"""Run the signed fixed-fixture GUI benchmark only on an authorized remote Mac."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time


def processes(executable):
    result = subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True, check=True)
    return [int(line.strip().split(None, 1)[0]) for line in result.stdout.splitlines()
            if line.strip() and len(line.strip().split(None, 1)) == 2
            and line.strip().split(None, 1)[1] == str(executable)]


def terminate(executable):
    for pid in processes(executable):
        subprocess.run(['kill', '-TERM', str(pid)], capture_output=True)
    deadline = time.monotonic() + 5
    while processes(executable) and time.monotonic() < deadline:
        time.sleep(0.05)
    if processes(executable):
        raise RuntimeError('App did not exit; preserve its installed bundle')


def launch(app, *arguments):
    subprocess.run(['open', '-n', '-a', str(app), '--args', *arguments], check=True, capture_output=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--signed-root', type=Path, required=True)
    parser.add_argument('--variant', choices=['baseline', 'candidate'], required=True)
    parser.add_argument('--run', required=True)
    args = parser.parse_args()
    home = Path.home()
    assert str(home) in ['/Users/fenglibin', '/Users/dhr'], 'Remote test host only'
    assert args.run.replace('-', '').isalnum() and len(args.run) <= 64
    original = home / 'Applications/小贴沙盒验证.app'
    executable = original / 'Contents/MacOS/ClipDeck'
    normal = home / 'Applications/小贴.app'
    normal_executable = normal / 'Contents/MacOS/ClipDeck'
    work = args.signed_root.resolve().parent / ('run-' + args.run)
    work.mkdir(exist_ok=False)
    backup = work / 'original-candidate.app'
    channel = home / 'Library/Containers/dev.clipdeck.sandboxcheck/Data/Library/Application Support/PasteLatency' / args.run
    channel.mkdir(parents=True, exist_ok=False)
    receiver = args.signed_root.resolve() / '小贴验收输入框.app'
    receiver_executable = receiver / 'Contents/MacOS/Receiver'
    assert original.is_dir() and not processes(executable), 'Existing candidate must be stopped'
    assert not processes(receiver_executable), 'Receiver must be stopped'
    for app in [args.signed_root / '小贴沙盒验证.app', receiver]:
        subprocess.run(['codesign', '--verify', '--strict', str(app)], check=True, capture_output=True)
    old_digest = hashlib.sha256(executable.read_bytes()).hexdigest()
    normal_running = bool(processes(normal_executable))
    result = {'variant': args.variant, 'run': args.run, 'clipboardOriginalRead': False,
              'normalAppWasRunning': normal_running, 'candidateOriginalRestored': False,
              'passed': False, 'channel': str(channel)}
    moved = False
    try:
        if normal_running:
            terminate(normal_executable)
        shutil.move(str(original), str(backup))
        moved = True
        shutil.copytree(args.signed_root / '小贴沙盒验证.app', original)
        launch(receiver, '--channel', str(channel))
        deadline = time.monotonic() + 5
        pids = []
        while time.monotonic() < deadline:
            pids = processes(receiver_executable)
            if len(pids) == 1:
                break
            time.sleep(0.05)
        assert len(pids) == 1, 'Receiver failed to start'
        launch(original, '--channel', str(channel), '--run', args.run,
               '--variant', args.variant, '--receiver', str(pids[0]), '--diagnostics')
        deadline = time.monotonic() + 70
        last_count = -1
        while time.monotonic() < deadline:
            path = channel / 'sender-report.json'
            if path.is_file():
                report = json.loads(path.read_text())
                count = len(report.get('samples', []))
                if count != last_count:
                    print(json.dumps({'variant': args.variant, 'samplesCompleted': count}), flush=True)
                    last_count = count
                if 'finishedAt' in report:
                    result['benchmark'] = report
                    result['passed'] = report.get('passed') is True
                    break
            time.sleep(0.1)
        else:
            raise RuntimeError('Benchmark deadline exceeded')
    except Exception as error:
        result['failure'] = str(error)
    finally:
        if moved:
            terminate(executable)
            terminate(receiver_executable)
            shutil.rmtree(original)
            shutil.move(str(backup), str(original))
            result['candidateOriginalRestored'] = hashlib.sha256(executable.read_bytes()).hexdigest() == old_digest
        if normal_running and not processes(normal_executable):
            launch(normal)
        result['normalAppRestoredIfNeeded'] = not normal_running or bool(processes(normal_executable))
        result['testProcessesStopped'] = not processes(executable) and not processes(receiver_executable)
        (work / 'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
        summary = {k: result[k] for k in ['variant', 'passed', 'candidateOriginalRestored',
                                         'normalAppRestoredIfNeeded', 'testProcessesStopped']}
        if 'benchmark' in result:
            for key in ['eventPostingAllowed', 'accessibilityTrusted', 'failure', 'textStatistics', 'imageStatistics']:
                if key in result['benchmark']:
                    summary[key] = result['benchmark'][key]
        if 'failure' in result:
            summary['runnerFailure'] = result['failure']
        print(json.dumps(summary, ensure_ascii=False), flush=True)
    return 0 if result['passed'] and result['candidateOriginalRestored'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
