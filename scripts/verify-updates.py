"""Validate the signed appcast against the actual DMG, ZIP and source identity."""
from pathlib import Path
import hashlib, plistlib, subprocess, sys, tempfile, xml.etree.ElementTree as ET


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, detail):
    if not condition:
        raise SystemExit(detail)


def signing_identity(target):
    output = subprocess.check_output(['codesign', '-dvv', str(target)], stderr=subprocess.STDOUT, text=True)
    authorities = [line.split('=', 1)[1].strip() for line in output.splitlines() if line.startswith('Authority=')]
    team = next((line.split('=', 1)[1].strip() for line in output.splitlines() if line.startswith('TeamIdentifier=')), '')
    require(authorities and team and team != 'not set', f'Unsigned or ad-hoc signature on {target}')
    return (authorities[0], team)


def verify_app(app, info, expected_identity=None):
    run('codesign', '--verify', '--deep', '--strict', '--all-architectures', app)
    identity = signing_identity(app)
    if expected_identity is not None:
        require(identity == expected_identity, f'Mismatched signing identity on {app}: {identity} != {expected_identity}')
    contents = app / 'Contents'
    for nested in ['Helpers/pinfind-semantic-worker', 'Frameworks/Sparkle.framework']:
        nested_id = signing_identity(contents / nested)
        require(nested_id == identity, f'Mismatched signing identity on {nested}: {nested_id} != {identity}')
    require(plistlib.loads((contents / 'Info.plist').read_bytes()) == info, 'Unexpected application metadata')
    for name in ['MacOS/Pinfind', 'Helpers/pinfind-semantic-worker', 'Frameworks/Sparkle.framework/Sparkle']:
        require('arm64' in run('lipo', '-archs', contents / name).split(), name)
    local_paths = [str(path).encode() + b'/' for path in (Path.home(), Path(__file__).resolve().parents[1])]
    for name in ['MacOS/Pinfind', 'Helpers/pinfind-semantic-worker']:
        binary = (contents / name).read_bytes()
        require(not any(path in binary for path in local_paths), f'Local build path embedded in {name}')
    for name in ['Sparkle-LICENSE', 'LICENSE.txt', 'NOTICE.md', 'THIRD-PARTY-NOTICES.md', 'AppIcon.icns']:
        require((contents / 'Resources' / name).is_file(), name)
    for source in (Path(__file__).resolve().parents[1] / 'LICENSES').glob('*.txt'):
        require((contents / 'Resources/LICENSES' / source.name).read_bytes() == source.read_bytes(),
                f'Mismatched license: {source.name}')
    return {str(p.relative_to(app)): (str(p.readlink()) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest())
            for p in app.rglob('*') if p.is_symlink() or p.is_file()}


def verify(folder):
    root = Path(__file__).resolve().parents[1]
    info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
    tools, = (root / '.build/artifacts').glob('*/Sparkle/bin')
    previous = (root / 'docs/references/previous-release.plist').read_bytes()
    account = plistlib.loads(previous)['CFBundleIdentifier']
    require(run(tools / 'generate_keys', '--account', account, '-p') == info['SUPublicEDKey'], 'Unexpected signing key')
    version = info['CFBundleShortVersionString']
    feed = folder / 'appcast.xml'
    archive = folder / f'Pinfind-{version}.zip'
    dmg = folder / f'Pinfind-{version}.dmg'
    run(tools / 'sign_update', '--account', account, '--verify', feed)
    channel, = ET.parse(feed).findall('./channel')
    require(channel.findtext('{*}bundleIdentifier') == info['CFBundleIdentifier'], 'Wrong bundle identifier')
    item, = channel.findall('item')
    for field, key in [('shortVersionString', 'CFBundleShortVersionString'), ('version', 'CFBundleVersion'),
                       ('minimumSystemVersion', 'LSMinimumSystemVersion')]:
        require(item.findtext('{*}' + field) == info[key], f'Wrong {field}')
    file, = item.findall('.//enclosure')
    prefix = f'https://github.com/kains2866/pinfind/releases/download/pinfind-v{version}/'
    require(file.get('url') == prefix + archive.name and file.get('length') == str(archive.stat().st_size), 'Wrong ZIP URL or size')
    signature, = [v for k, v in file.attrib.items() if k.endswith('}edSignature')]
    run(tools / 'sign_update', '--account', account, '--verify', archive, signature)
    run('codesign', '--verify', '--strict', dmg)
    dmg_identity = signing_identity(dmg)
    run('hdiutil', 'verify', '-quiet', dmg)
    with tempfile.TemporaryDirectory(prefix='pinfind-verify-') as temp:
        unpacked, mount = Path(temp) / 'zip', Path(temp) / 'mount'
        run('ditto', '-x', '-k', archive, unpacked)
        app, = unpacked.glob('*.app')
        require(app.name == 'Pinfind.app', 'Unexpected ZIP layout')
        files = verify_app(app, info, expected_identity=dmg_identity)
        require((app / 'Contents/Resources/References/previous-release.plist').read_bytes() == previous,
                'Unexpected profile migration reference')
        mount.mkdir()
        run('hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', mount, dmg)
        try:
            require((mount / 'Applications').readlink() == Path('/Applications'), 'Missing Applications link')
            require(verify_app(mount / app.name, info, expected_identity=dmg_identity) == files, 'DMG and ZIP contain different apps')
        finally:
            run('hdiutil', 'detach', mount)
    print(f'PASS Pinfind {version} build {info["CFBundleVersion"]}, signed feed, archive and matching DMG ({len(files)} files)')


if __name__ == '__main__':
    verify(Path(sys.argv[1]).resolve())
