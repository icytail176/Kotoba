"""Run matching release-mode data workloads in disposable source trees, on one host."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
W1 = '81ec27631d539d0fb9ec9ca36372abb012a0b36f'
CARGO = ROOT / 'windows' / 'src-tauri'


def measure(folder, target, current):
    label = 'candidate' if current else 'W1'
    work = folder / label
    work.mkdir()
    package = work / 'windows' / 'src-tauri'
    if current:
        shutil.copytree(CARGO, package, ignore=shutil.ignore_patterns('target', 'gen', '.DS_Store'))
        for name in ('windows/tests/fixtures', 'shared/vocabulary'):
            shutil.copytree(ROOT / name, work / name)
    else:
        archive = folder / 'w1.tar'
        subprocess.run(['git', 'archive', '-o', archive, W1, 'windows/src-tauri',
                        'windows/tests/fixtures', 'shared/vocabulary'], cwd=ROOT, check=True)
        subprocess.run(['tar', '-xf', archive, '-C', work], check=True)
    # The data benchmark needs no running WebView. Keep all instrumentation out
    # of the shipping binary and leave the checked-out source trees untouched.
    assets = work / 'windows' / 'build'
    assets.mkdir()
    (assets / 'index.html').write_text('<!doctype html><title>Test</title>', encoding='utf-8')
    with (package / 'Cargo.toml').open('a', encoding='utf-8') as file:
        file.write('\n[features]\nmeasure_current = []\n')
    module = package / 'src' / ('product/automatic/mod.rs' if current else 'lib.rs')
    with module.open('a', encoding='utf-8') as file:
        file.write('\n#[cfg(test)]\nmod performance;\n')
    shutil.copyfile(Path(__file__).with_name('performance.rs'), module.parent / 'performance.rs')
    output = folder / (label + '.json')
    command = ['cargo', 'test', '--release', '--locked', '--offline', '--lib']
    if current:
        command.extend(['--features', 'measure_current'])
    command.extend(['rc_data_workload', '--', '--nocapture', '--test-threads=1'])
    env = dict(os.environ, CARGO_TARGET_DIR=str(target), KOTOBA_MEASURE_FILE=str(output))
    subprocess.run(command, env=env, cwd=package, check=True)
    result = json.loads(output.read_text(encoding='utf-8'))
    assert result['current'] == current
    print('Kotoba performance', label, json.dumps(result, sort_keys=True), flush=True)
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    options = parser.parse_args()
    target_dir = Path(os.environ.get('CARGO_TARGET_DIR', CARGO / 'target')).resolve()
    with tempfile.TemporaryDirectory(prefix='kotoba-compare-') as directory:
        results = {key: measure(Path(directory), target_dir, key == 'candidate')
                   for key in ('W1', 'candidate')}
        options.output.write_text(json.dumps(results, indent=2) + '\n', encoding='utf-8')
