"""Compare Pricing edits by running them against a fixed set of inputs."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
pricing = (root / 'Fixture/Sources/Pricing/Pricing.swift').read_text()
witnesses = {
    'boundary': ('units >= 3', 'units > 3'),
    'connector': ('&&', '||'),
    'drop-right': ('units >= 3 && member', 'units >= 3'),
    'guard': ('units > 0', 'units <= 0'),
    'fallback': ('override ?? 5', '5'),
    'default-rate': ('override ?? 5', 'override ?? 6'),
    'swap': ('member ? 2 : 1', 'member ? 1 : 2'),
    'always-member': ('member ? 2 : 1', '2'),
    'divide': ('units * rate', 'units / rate'),
    'surcharge': ('rate - discount', 'rate + discount'),
    'case': ('name.uppercased()', 'name.lowercased()'),
    'order': ('offers.first', 'offers.last'),
    'mask': ('flags & 3', 'flags | 3'),
    'side-effect': ('cart.append(item)', ''),
}
probe = """
    func output() -> String {
        var cart = ["Milk"]
        record("Tea", in: &cart)
        var data = [display("Tea"), String(describing: featured([7, 3])), cart.description]
        for n in -1...7 {
            data.append(String(priority(flags: n)))
            for m in [false, true] {
                data.append(String(eligible(units: n, member: m)))
                for rate in [nil, 8] {
                    data.append(String(price(units: n, override: rate, member: m)))
                }
            }
        }
        return data.joined(separator: ",")
    }
"""

def universal(repo, directory):
    env = dict(os.environ, PYTHONPATH=str(repo.resolve()), PYTHONDONTWRITEBYTECODE='1')
    (directory / 'Pricing.swift').write_text(pricing)
    subprocess.run([sys.executable, '-m', 'universalmutator.genmutants', 'Pricing.swift',
                    'swift', '--noCheck'], cwd=directory, env=env, check=True,
                   stdout=subprocess.DEVNULL)
    files = sorted(directory.glob('Pricing.mutant.*.swift'))
    if not files:
        raise RuntimeError('No UniversalMutator edits generated')
    library = Path(subprocess.check_output(['xcrun', '--sdk', 'macosx',
                   '--show-sdk-platform-path'], text=True).strip()) / 'Developer'
    tests = (root / 'Fixture/Tests/PricingTests/PricingTests.swift').read_text()
    (directory / 'Cases.swift').write_text(tests.replace('@testable import Pricing', ''))
    flags = ['swiftc', '-module-name', 'Pricing', '-I', library / 'usr/lib',
             '-F', library / 'Library/Frameworks', '-whole-module-optimization',
             '-emit-sil', 'Cases.swift', '-o', os.devnull]
    subprocess.run(flags + ['Pricing.swift'], cwd=directory, check=True)
    print('UniversalMutator generated', len(files))
    return [f.read_text() for f in files if subprocess.run(flags + [f], cwd=directory,
            stderr=subprocess.DEVNULL).returncode == 0]

def candidates(path):
    rows = json.loads(path.read_text())
    files = []
    if isinstance(rows, list):
        for mutation in rows:
            if mutation['path'] != 'Sources/Pricing/Pricing.swift':
                raise ValueError('Run discovery on Fixture alone')
            files.append(pricing[:mutation['start']] + mutation['replacement'] + pricing[mutation['end']:])
    elif 'mutants' in rows:
        for mutation in rows['mutants']:
            start, end = mutation['utf8Start'], mutation['utf8End']
            if pricing[start:end] != mutation['original']:
                raise ValueError('Plan does not match fixture')
            files.append(pricing[:start] + mutation['replacement'] + pricing[end:])
    else:
        for file in rows['mappings']:
            for mutation in file['mappings']:
                snapshot = mutation['snapshot']
                lines = pricing.splitlines(keepends=True)
                i = mutation['position']['line'] - 1
                if lines[i].count(snapshot['before']) != 1:
                    raise ValueError('Ambiguous edit position')
                replacement = '' if snapshot['after'] == 'removed line' else snapshot['after']
                lines[i] = lines[i].replace(snapshot['before'], replacement)
                files.append(''.join(lines))
    if not files:
        raise RuntimeError('Empty mutation plan')
    return files

def check(files, directory):
    examples = [pricing]
    for before, after in witnesses.values():
        if pricing.count(before) != 1:
            raise ValueError(before)
        examples.append(pricing.replace(before, after))
    code = directory / 'main.swift'
    with code.open('w') as stream:
        for i, source in enumerate(examples + files):
            print('struct Case%d {' % i, source, probe, '}', 'print(Case%d().output())' % i,
                  sep='\n', file=stream)
    executable = directory / 'probe'
    subprocess.run(['swiftc', code, '-o', executable], check=True)
    outputs = subprocess.check_output([executable], text=True).splitlines()
    if len(outputs) != len(examples) + len(files) or len(set(outputs[:len(examples)])) != len(examples):
        raise RuntimeError('Indistinguishable witnesses or incomplete probe')
    observed = set(outputs[len(examples):])
    matched = [name for name, output in zip(witnesses, outputs[1:]) if output in observed]
    print(len(files), 'candidates,', len(observed - {outputs[0]}), 'distinct changed outputs')
    print(f'{len(matched)}/{len(witnesses)} witnesses matched:', ', '.join(matched))
    print('Missing:', ', '.join(name for name in witnesses if name not in matched))

if __name__ == '__main__':
    path = Path(sys.argv[1])
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        check(universal(path, directory) if path.is_dir() else candidates(path), directory)
