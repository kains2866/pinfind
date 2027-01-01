#!/usr/bin/env python3
"""Check the fork's installation/data identity and disabled upstream lifecycle hooks."""
import base64, json, pathlib, plistlib, re
root = pathlib.Path(__file__).resolve().parents[1]
info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
identity = 'io.github.kains2866.pinfind'
assert info['CFBundleIdentifier'] == identity
assert info['CFBundleExecutable'] == 'Pinfind'
assert info['CFBundleName'] == 'Pinfind'
previous = plistlib.loads((root / 'docs/references/previous-release.plist').read_bytes())['CFBundleIdentifier']
assert previous != identity and re.fullmatch(r'io\.github\.kains2866\.[a-z0-9-]+', previous)
assert info['CFBundleDisplayName'] == 'Pinfind'
assert info['CFBundleURLTypes'] == [{'CFBundleURLName': identity, 'CFBundleURLSchemes': ['kains-pinfind']}]
assert info['PinfindUpdateFeedURL'] == 'https://api.github.com/repos/kains2866/pinfind/releases/latest'
assert 'PinfindUpdatePublicKey' not in info
retired = json.loads((root / 'docs/references/legacy-identifiers.json').read_text())
for parent in ('Sources', 'Tests', 'Resources', 'scripts', '.github', 'docs'):
    for path in (root / parent).rglob('*'):
        if (root / 'docs/references') in path.parents or '__pycache__' in path.parts:
            continue
        text = path.name
        if path.is_file() and path.suffix in ('.swift', '.c', '.h', '.plist', '.json', '.sh', '.py', '.md', '.yml', '.txt', '.svg'):
            text += '\n' + path.read_text()
        if parent == 'Sources':
            assert not any(value.lower() in text.lower() for value in retired['upstreamOnly']), path
        for name in retired['retiredNames']:
            assert name.lower() not in text.lower(), f'Retired identifier {name} in {path}'
for path in [root / 'Package.swift', root / 'AGENTS.md', root / 'PRIVACY.md', root / 'SECURITY.md', root / 'CHANGELOG.md']:
    text = path.read_text().lower()
    assert not any(name.lower() in text for name in retired['retiredNames']), path
app = (root / 'Sources/PinfindApp/AppDelegate.swift').read_text()
profile = (root / 'Sources/PinfindCore/FileSearchProfile.swift').read_text()
assert identity in profile and 'Library/Application Support/' in profile and 'Library/Caches/' in profile
assert 'FileSearchProfile.data' in app and 'index.pinfind' in app
for module in ['PinfindApp/AITopics/AITopicManager', 'PinfindApp/ExternalDriveCatalog',
               'PinfindApp/SearchViewController', 'PinfindContent/PinfindExtension']:
    assert 'FileSearchProfile.data' in (root / f'Sources/{module}.swift').read_text(), module
assert f'Library/Application Support/{identity}/SemanticModels' in (root / 'Sources/PinfindSemanticCore/ModelFiles.swift').read_text()
cli = (root / 'Sources/pinfind-cli/main.swift').read_text()
assert 'FileSearchProfile.cliIndex' in cli and 'cli-index.pinfind' in profile
builder = (root / 'scripts/build-app.sh').read_text()
assert 'Pinfind_PinfindApp.bundle' in builder and 'docs/references/previous-release.plist' in builder
assert 'docs/references/previous-release.plist' in (root / 'scripts/build-updates.sh').read_text()
assert 'pinfind-semantic-worker' in builder
assert 'UpdateManager.shared.start()' in app
assert 'SystemUpdateFiles()' not in app
assert 'FileSearchProfile.identifier' in (root / 'Sources/PinfindCore/Update/UpdateInstaller.swift').read_text()
assert 'sign-update.swift' not in (root / 'scripts/package.sh').read_text()
manager = (root / 'Sources/PinfindApp/UpdateManager.swift').read_text()
assert all(name not in manager for name in ['UpdateClient(', 'UpdateInstaller(', 'UpdateRelauncher(', 'SystemUpdateFiles('])
assert 'PinfindRelease.check' in manager and 'UpdateTransfer(offer:' in manager
release = (root / 'Sources/PinfindApp/PinfindRelease.swift').read_text()
assert 'https://github.com/kains2866/pinfind' in release
assert info['PinfindUpdateFeedURL'] in release and 'SUFeedURL' not in info
assert len(base64.b64decode(info['SUPublicEDKey'], validate=True)) == 32
assert all(info[key] is True for key in ('SUVerifyUpdateBeforeExtraction', 'SURequireSignedFeed', 'SURequireFeedBundleIdentifier'))
assert all(info[key] is False for key in ('SUEnableAutomaticChecks', 'SUAutomaticallyUpdate', 'SUEnableSystemProfiling'))
assert (root / 'Resources/Pinfind.icns').is_file()
trust = (root / 'Sources/PinfindCore/Update/GitHubUpdateClient.swift').read_text()
assert 'isValidSignature' in trust
repository = 'https://github.com/kains2866/pinfind'
assert repository in trust
signing = (root / 'scripts/sign-update.swift').read_text()
assert repository + '/releases/download/' in signing and identity + '.release/' in signing
print('PASS: independent app, storage and CLI, upstream update and authorization hooks disabled')
