#!/usr/bin/env python3
"""Check the fork's installation/data identity and disabled upstream lifecycle hooks."""
import pathlib, plistlib, re
root = pathlib.Path(__file__).resolve().parents[1]
info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
identity = 'io.github.kains2866.fox-find'
assert info['CFBundleIdentifier'] == identity
assert info['CFBundleExecutable'] == 'FoxFind'
assert info['CFBundleName'] == 'Fox Find'
assert info['CFBundleURLTypes'] == [{'CFBundleURLName': identity, 'CFBundleURLSchemes': ['kains-fox-find']}]
assert 'FoxUpdatePublicKey' not in info
for path in (root / 'Sources').rglob('*.swift'):
    text = path.read_text()
    assert 'github.com/livindesign/fox-find' not in text.lower(), path
    assert 'find.oiloil.org' not in text.lower(), path
    assert 'Library/Application Support/Oil Find' not in text, path
    assert 'Library/Caches/Oil Find' not in text, path
    assert 'Library/Application Support/Local Find' not in text, path
    assert 'Library/Caches/Local Find' not in text, path
    assert 'LegacyAuthorizationCleanup' not in text, path
    assert 'com.oiloil.find.trial' not in text, path
app = (root / 'Sources/FoxFindApp/AppDelegate.swift').read_text()
profile = (root / 'Sources/FoxFindCore/FileSearchProfile.swift').read_text()
assert identity in profile and 'Library/Application Support/' in profile and 'Library/Caches/' in profile
assert 'FileSearchProfile.data' in app and 'index.oilfind' in app
for module in ['FoxFindApp/AITopics/AITopicManager', 'FoxFindApp/ExternalDriveCatalog',
               'FoxFindApp/SearchViewController', 'FoxFindContent/LocalFindExtension']:
    assert 'FileSearchProfile.data' in (root / f'Sources/{module}.swift').read_text(), module
assert f'Library/Application Support/{identity}/SemanticModels' in (root / 'Sources/FoxFindSemanticCore/ModelFiles.swift').read_text()
cli = (root / 'Sources/foxfind-cli/main.swift').read_text()
assert 'FileSearchProfile.cliIndex' in cli and 'cli-index.oilfind' in profile
for parent in ('Sources', 'Tests'):
    for path in (root / parent).rglob('*'):
        assert not path.name.startswith(('OilFind', 'COilFind', 'LocalFindContent', 'oilfind-cli', 'coilfind')), path
        if path.suffix in ('.swift', '.c', '.h'):
            assert not re.search(r'\b(?:OilFind\w*|COilFind|LocalFindContent)\b', path.read_text()), path
assert 'FoxFind_FoxFindApp.bundle' in (root / 'scripts/build-app.sh').read_text()
assert 'UpdateManager.shared.start()' not in app
assert 'SystemUpdateFiles()' not in app
assert 'FileSearchProfile.identifier' in (root / 'Sources/FoxFindCore/Update/UpdateInstaller.swift').read_text()
assert 'app.localfind.desktop' not in (root / 'scripts/build-app.sh').read_text()
assert 'sign-update.swift' not in (root / 'scripts/package.sh').read_text()
manager = (root / 'Sources/FoxFindApp/UpdateManager.swift').read_text()
assert re.search(r'(?<!\w)UpdateClient\(', manager) is None
assert 'GitHubUpdateClient(publicKey:' in manager and 'signature: FoxUpdateSignature()' in manager
trust = (root / 'Sources/FoxFindCore/Update/GitHubUpdateClient.swift').read_text()
assert 'isValidSignature' in trust
repository = 'https://github.com/kains2866/fox-find'
assert repository in trust
signing = (root / 'scripts/sign-update.swift').read_text()
assert repository + '/releases/download/' in signing and identity + '.release/' in signing
print('PASS: independent app, storage and CLI, upstream update and authorization hooks disabled')
