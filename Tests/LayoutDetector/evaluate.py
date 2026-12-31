"""Offline, end-to-end evaluation of the shipped Swift detector. No user text."""
import argparse
from collections import defaultdict
from pathlib import Path
import random
import re
import runpy
import secrets
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
SWIFT = """
import Foundation
let detector = try LayoutDetector.bundled()
while let s = readLine() {
    if let d = detector.detect(s) { print(d.word + "\\t" + d.reading) }
    else { print("-") }
}
"""


def reproduce(source, output):
    # Use the real sampler, including its validation set. Never guess which
    # examples an old set of weights has seen.
    argv = sys.argv
    try:
        sys.argv = [str(HERE / "train.py"), str(source), str(output)]
        state = runpy.run_path(sys.argv[0])
    finally:
        sys.argv = argv
    if output.read_bytes() != (PROJECT / 'Sources/LayoutWeights.swift').read_bytes():
        sys.exit("Cannot reproduce the bundled model. Check the dictionary and training environment.")
    return state


def examples(state, seed):
    rng = random.Random(seed)
    seen = state['positive'] | state['negative'] | state['hold']
    # Exclude hand-written regression inputs, even if the model did not see them.
    fixed = re.findall(r'"([ -~]+?)"', (HERE / 'main.swift').read_text())
    seen.update(x.lower().replace(' ', '').rstrip('!?') for x in fixed)
    decode = dict(zip(state['KEYS'], state['BPMF']))
    cases = {}
    dictionary = defaultdict(list)
    for score, codes, word in state['rows']:
        if len(codes) >= 2:
            dictionary[tuple(codes)].append((score, word))

    def encode(codes):
        return ''.join(c if c[-1] in '3467' else c + ' ' for c in codes)

    def add(group, raw, word=None, codes=()):
        if not 5 <= len(raw) <= 36 or raw in cases or raw.lower().replace(' ', '') in seen:
            return
        reading = '　'.join(''.join(decode[c] for c in syllable) for syllable in codes)
        cases[raw] = (group, word, reading)

    common = []
    for codes, entries in dictionary.items():
        # The most frequent published spelling is a reference, not ground
        # truth for a homophone. Keep ambiguous readings in a separate row.
        score, word = entries[0]
        if len(entries) > 1:
            group = 'ambiguous'
        elif score >= -5.4:
            group = 'common'
            if len(codes) == 2:
                common.append((codes, word))
        else:
            group = 'rare'
        add(group, encode(codes), word, codes)

    for _ in range(20000):
        parts = rng.sample(common, rng.randint(2, 5))
        codes = sum((p[0] for p in parts), ())
        if codes in dictionary:
            continue
        raw = encode(codes)
        word = ''.join(p[1] for p in parts)
        group = 'long-combination' if len(raw) > 26 or len(codes) > 8 else 'short-combination'
        add(group, raw, word, codes)
        # Alter an arbitrary letter, not a hard-coded position or syllable.
        letters = [i for i, c in enumerate(raw) if c.isalpha()]
        if letters:
            i = rng.choice(letters)
            add('doubled-letter', raw[:i] + raw[i] + raw[i:], word, codes)

    for w in sorted(set(state['eng'])):
        add('English', w)
    for _ in range(30000):
        x, y = rng.sample(state['eng'], 2)
        a, b = rng.choices('3467', k=2)
        tag = x[:3] + a + y[:3] + b
        add('identifier', tag)
        add('command', 'git ' + x + ' ' + tag)
        add('URL', 'https://' + x + '.org/' + tag)
    return cases


def evaluate(binary, cases):
    lines = subprocess.run([binary], input='\n'.join(cases) + '\n', text=True,
                           capture_output=True, check=True).stdout.splitlines()
    if len(lines) != len(cases):
        sys.exit("Incomplete detector output")
    stats = defaultdict(lambda: [0] * 5)
    for result, (group, word, reading) in zip(lines, cases.values()):
        counts = stats[group]
        counts[0] += 1
        if result == '-':
            counts[3] += 1
        else:
            actual, phonetics = result.split('\t')
            counts[1 if actual == word else 2] += 1
            counts[4] += int(phonetics == reading)
    print('group                 total    exact    other  skipped  reading')
    for group, counts in stats.items():
        print(f'{group:20}', ' '.join(f'{n:8d}' for n in counts))
    return stats


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('dictionary', type=Path, help='compiled public McBopomofo data.txt')
    ap.add_argument('--seed', type=int, default=secrets.randbits(32))
    ap.add_argument('--before', type=Path, help='trusted previous LayoutDetector.swift with the same weights')
    args = ap.parse_args()
    with tempfile.TemporaryDirectory(prefix='gu-eval-') as scratch:
        temp = Path(scratch)
        state = reproduce(args.dictionary, temp / 'rebuilt.swift')
        cases = examples(state, args.seed)
        print(f'Seed {args.seed}, {len(cases)} distinct inputs')
        runner = temp / 'main.swift'
        runner.write_text(SWIFT)

        def run(source):
            print(source)
            binary = temp / ('before' if source is args.before else 'after')
            subprocess.run(['xcrun', 'swiftc', '-O', '-swift-version', '5',
                            '-module-cache-path', str(temp / 'cache'), str(source),
                            str(temp / 'rebuilt.swift'), str(runner), '-o', str(binary)], check=True)
            return evaluate(binary, cases)

        before = run(args.before) if args.before else None
        after = run(PROJECT / 'Sources/LayoutDetector.swift')
        if before:
            regressions = []
            for group in after:
                if after[group][2] > before[group][2]:
                    regressions.append(f'More non-reference substitutions in {group}.')
                if after[group][1] < before[group][1]:
                    regressions.append(f'Fewer exact matches in {group}.')
            if regressions:
                sys.exit(' '.join(regressions) + ' Review before shipping.')


if __name__ == '__main__':
    main()
