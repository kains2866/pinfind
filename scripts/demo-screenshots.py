#!/usr/bin/env python3
"""Render native README screenshots from six fictional index entries, without scanning a disk."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
def tool(name, *args):
    return ['bash', '-c', 'source scripts/swift-environment.sh; exec "$@"', 'foxfind-tool', name, *args]

subprocess.run(['bash', 'scripts/build-app.sh', '--debug'], cwd=root, check=True)
app = root / 'build/debug/Fox Find.app/Contents/MacOS/FoxFind'
binary = Path(subprocess.check_output(tool('swift', 'build', '--show-bin-path'), cwd=root, text=True).strip())
output = root / 'docs/assets/screenshots'
output.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix='foxfind-demo-') as temporary:
    work = Path(temporary)
    fixture = work / 'fixture.swift'
    fixture.write_text('''import Foundation
import FoxFindCore
let names = ["", "2026 Product plan.pdf", "2026 Brand guidelines.docx", "2026 Budget.xlsx", "2026 Launch deck.pptx", "2026 Moodboard.png", "2026 Resources"]
var b = ScanBuffer()
b.ids = (0..<names.count).map(UInt32.init); b.parents = Array(repeating: 0, count: names.count)
b.sizes = [0,2400000,810000,47000,18200000,3200000,0]; b.mtimes = Array(repeating: 1_790_000_000, count: names.count)
b.flags = [1,128,128,128,128,128,1]; b.depths = [0,1,1,1,1,1,1]; b.kinds = [1,3,3,3,3,4,1]
b.nameLens = names.map { UInt32($0.utf8.count) }; b.nameBytes = Array(names.joined().utf8)
let store = IndexStore(scan: ScanOutput(buffers: [b], count: names.count, homeIndex: .max, elapsed: 0, finishedAt: 0), config: IndexConfig(rootPath: "/Projects"))
try store.save(to: CommandLine.arguments[1])
''')
    if (binary / 'FoxFindCore.o').is_file():
        # Swift Build produces a single object per target and a separate Clang module map.
        module = binary.parents[1] / 'Intermediates.noindex/FoxFind.build/Debug/CFoxFind-t.build/CFoxFind.modulemap'
        includes = ['-I', str(binary), '-Xcc', f'-fmodule-map-file={module}']
        objects = [binary / 'FoxFindCore.o', binary / 'CFoxFind.o']
    else:
        includes = ['-I', str(binary / 'Modules'), '-I', str(binary / 'CFoxFind.build')]
        objects = sorted((binary / 'FoxFindCore.build').glob('*.o')) + sorted((binary / 'CFoxFind.build').rglob('*.o'))
    subprocess.run(tool('swiftc', *includes, str(fixture), *map(str, objects), '-o', str(work / 'fixture')), check=True, cwd=root)
    database = work / 'demo.oilfind'
    subprocess.run([str(work / 'fixture'), str(database)], check=True)
    profile = work / 'profile'; profile.mkdir()
    environment = dict(os.environ, LOCALFIND_TEST_PROFILE=str(profile))
    for language in ['en', 'zh']:
        for name, appearance, state, extra in [
            ('search-dark', 'dark', 'results', []),
            ('grid-light', 'light', 'results', ['--grid', 'true']),
            ('actions-dark', 'dark', 'actions', []),
            ('conversations-light', 'light', 'conversations', []),
            ('conversations-dark', 'dark', 'conversations', []),
        ]:
            query = ('包装' if language == 'zh' else 'Packaging') if state == 'conversations' else '2026'
            subprocess.run([str(app), '--snapshot', str(output / f'{name}-{language}.png'),
                            '--db', str(database), '--query', query, '--state', state,
                            '--appearance', appearance, '--language', language, '--inline-preview', 'false', *extra],
                           env=environment, cwd=root, check=True)
