"""Run the real driver in two disposable signed apps. Never launch the user's application."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os, plistlib, re, shutil, subprocess, tempfile, threading, time, uuid


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


class Feed(SimpleHTTPRequestHandler):
    def do_GET(self):
        self.server.visits.append(self.path)
        super().do_GET()

    def copyfile(self, source, output):
        first_attempt = self.path.startswith('/upgrade/') and self.server.visits.count(self.path) == 1
        if self.path.endswith('.zip') and (first_attempt or self.path.startswith(('/cancel/', '/disconnect/'))):
            try:
                while chunk := source.read(32768):
                    output.write(chunk)
                    if self.path.startswith('/disconnect/'):
                        self.close_connection = True
                        return
                    time.sleep(.04)
            except (ConnectionResetError, BrokenPipeError):
                pass
        else:
            super().copyfile(source, output)


def exercise(root, server):
    identity = os.environ['PINFIND_SIGN_IDENTITY']
    run('swift', 'package', 'resolve', env=dict(os.environ, PINFIND_SPARKLE='1'))
    artifact, = Path('.build/artifacts').glob('*/Sparkle')
    tools = artifact / 'bin'
    seed, public = subprocess.check_output(['swift', '-e', '''import CryptoKit
let k = Curve25519.Signing.PrivateKey()
print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())''']).split()
    app = root / 'PinfindFixture.app'
    contents = app / 'Contents'
    binary = contents / 'MacOS/Fixture'
    binary.parent.mkdir(parents=True)
    (contents / 'Resources').mkdir()
    info = plistlib.loads(Path('Resources/Info.plist').read_bytes())
    for key in ['CFBundleURLTypes', 'CFBundleIconFile', 'PinfindUpdateFeedURL']:
        info.pop(key, None)
    info.update(CFBundleIdentifier='org.pinfind.fixture.' + uuid.uuid4().hex, CFBundleExecutable='Fixture',
                CFBundleDisplayName='PinfindFixture', CFBundleName='PinfindFixture', SUPublicEDKey=public.decode(),
                NSAppTransportSecurity={'NSAllowsLocalNetworking': True})
    plist = contents / 'Info.plist'
    plist.write_bytes(plistlib.dumps(info))
    run('swiftc', '-swift-version', '5', '-DPINFIND_SPARKLE', '-F', artifact / 'Sparkle.xcframework/macos-arm64_x86_64',
        '-Xlinker', '-rpath', '-Xlinker', '@executable_path/../Frameworks', 'Sources/FoxFindApp/PinfindRelease.swift',
        'Sources/FoxFindApp/UpdateTransfer.swift', 'scripts/test_sparkle_update.swift', '-o', binary)
    run('bash', 'scripts/embed-sparkle.sh', app)
    for build in [2, 1]:
        info.update(CFBundleVersion=str(build), CFBundleShortVersionString=f'{build}.0.0')
        plist.write_bytes(plistlib.dumps(info))
        run('codesign', '--force', '--sign', identity, '--options', 'runtime', app)
        run('codesign', '--verify', '--strict', '--deep', app)
        if build == 2:
            run('ditto', '-c', '-k', '--keepParent', app, root / 'next.zip')
    old = binary.read_bytes()
    sample = root / 'sample.txt'
    sample.write_text('unchanged')
    for mode in ['bad-feed', 'wrong-app', 'downgrade', 'bad-zip', 'broken-app', 'disconnect', 'cancel', 'verify-cancel', 'blocked', 'upgrade']:
        path = root / 'http' / mode
        path.mkdir()
        base = f'http://127.0.0.1:{server.server_port}/{mode}/'
        zipfile = path / 'Pinfind-2.0.0.zip'
        feed = path / 'appcast.xml'
        shutil.copyfile(root / 'next.zip', zipfile)
        run(tools / 'generate_appcast', '--ed-key-file', '-', '--maximum-deltas', '0', '--download-url-prefix', base, path, input=seed + b'\n')
        xml = feed.read_bytes()
        if mode in ['wrong-app', 'downgrade', 'bad-feed', 'broken-app']:
            if mode == 'wrong-app':
                changed = xml.replace(info['CFBundleIdentifier'].encode(), b'org.pinfind.other')
            elif mode == 'broken-app':
                folder = root / 'damaged'
                run('ditto', '-x', '-k', zipfile, folder)
                (folder / app.name / 'Contents/Resources/Sparkle-LICENSE').write_text('invalid')
                zipfile.unlink()
                run('ditto', '-c', '-k', '--keepParent', folder / app.name, zipfile)
                signature = subprocess.check_output([tools / 'sign_update', '--ed-key-file', '-', '-p', zipfile], input=seed + b'\n').strip()
                changed = re.sub(rb'sparkle:edSignature="[^"]+"', b'sparkle:edSignature="' + signature + b'"', xml)
                changed = re.sub(rb'length="[0-9]+"', f'length="{zipfile.stat().st_size}"'.encode(), changed)
            else:
                value = b'0' if mode == 'downgrade' else b'3'
                changed = xml.replace(b'<sparkle:version>2<', b'<sparkle:version>' + value + b'<')
            assert xml != changed
            feed.write_bytes(changed)
            if mode != 'bad-feed':
                run(tools / 'sign_update', '--ed-key-file', '-', feed, input=seed + b'\n')
        elif mode == 'bad-zip':
            data = bytearray(zipfile.read_bytes())
            data[len(data) // 2] ^= 1
            zipfile.write_bytes(data)
        run(binary, mode, base, str(zipfile.stat().st_size), timeout=55)
        attempts = 2 if mode == 'upgrade' else 1
        assert server.visits.count(f'/{mode}/appcast.xml') == attempts, server.visits
        downloads = 0 if mode in ['wrong-app', 'downgrade', 'bad-feed'] else attempts
        assert server.visits.count(f'/{mode}/{zipfile.name}') == downloads, server.visits
        marker = root / 'reopened'
        if mode == 'upgrade':
            deadline = time.monotonic() + 30
            while not marker.exists() and time.monotonic() < deadline:
                time.sleep(.1)
            assert marker.read_text() == str(app)
            assert plistlib.loads(plist.read_bytes())['CFBundleVersion'] == '2'
        else:
            assert not marker.exists() and binary.read_bytes() == old
            assert plistlib.loads(plist.read_bytes())['CFBundleVersion'] == '1'
        run('codesign', '--verify', '--deep', '--strict', app)
        assert sample.read_text() == 'unchanged'
        print('PASS', mode, flush=True)


if __name__ == '__main__':
    os.chdir(Path(__file__).resolve().parents[1])
    with tempfile.TemporaryDirectory(prefix='pinfind-fixture-') as temp:
        root = Path(temp).resolve()
        (root / 'http').mkdir()
        with ThreadingHTTPServer(('127.0.0.1', 0), partial(Feed, directory=root / 'http')) as server:
            server.visits = []
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                exercise(root, server)
            finally:
                server.shutdown()
