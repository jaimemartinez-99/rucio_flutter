import argparse
from base64 import b64decode, b64encode
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from zipfile import ZipFile, ZIP_DEFLATED

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from publish_android_release import (
    BUCKET, PACKAGE, PROJECT, ROOT, command, configuration, immutable_upload, request,
)


def signing_key():
    path = Path.home() / '.rucio/signing/windows-ed25519.key'
    key = Ed25519PrivateKey.from_private_bytes(path.read_bytes())
    source = (ROOT / 'lib/config/windows_update_key.dart').read_text(encoding='utf-8')
    expected = re.search(r"windowsUpdateKey\s*=\s*'([^']+)'", source)[1]
    if key.public_key().public_bytes_raw() != b64decode(expected):
        raise RuntimeError('La clave privada no corresponde a esta instalación.')
    return key


def package(version, build, notes, key):
    folder = ROOT / 'build/windows/x64/runner/Release'
    actual = command(['powershell.exe', '-NoProfile', '-Command',
                      "(Get-Item -LiteralPath 'build/windows/x64/runner/Release/rucio_flutter.exe').VersionInfo.FileVersion"])
    if actual.strip() != f'{version}+{build}':
        raise RuntimeError('El ejecutable no corresponde a la versión de pubspec.yaml.')
    output = ROOT / f'build/releases/{build}/windows'
    output.mkdir(parents=True, exist_ok=True)
    artifact = output / 'rucio-x64.zip'
    with ZipFile(artifact, 'w', compression=ZIP_DEFLATED) as archive:
        for path in sorted(folder.rglob('*')):
            if path.is_file():
                name = path.relative_to(folder).as_posix()
                if path.is_symlink() or not all(re.fullmatch(r'[\w-][\w.-]*', part, re.ASCII)
                                                and not part.endswith('.') for part in name.split('/')):
                    raise RuntimeError(f'Ruta de distribución inesperada: {name}')
                archive.write(path, name)
    with ZipFile(artifact) as archive:
        required = {'rucio_flutter.exe', 'flutter_windows.dll', 'data/app.so',
                    'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin'}
        if not required.issubset(archive.namelist()) or archive.testzip() is not None:
            raise RuntimeError('El paquete está incompleto o dañado.')
        if sum(item.file_size for item in archive.infolist()) > 200 * 1024 * 1024:
            raise RuntimeError('El contenido supera 200 MB.')
    data = artifact.read_bytes()
    if len(data) > 50 * 1024 * 1024:
        raise RuntimeError('El ZIP supera 50 MB.')
    release = {
        'schema': 1, 'packageId': PACKAGE, 'platform': 'windows-x64',
        'version': version, 'buildNumber': build, 'notes': notes,
        'path': f'windows/{build}/rucio-x64.zip', 'bytes': len(data),
        'sha256': hashlib.sha256(data).hexdigest(),
    }
    payload = json.dumps(release, ensure_ascii=False).encode('utf-8')
    manifest = json.dumps({
        'payload': b64encode(payload).decode(),
        'signature': b64encode(key.sign(payload)).decode(),
    }).encode()
    (output / 'latest.json').write_bytes(manifest)
    return release, data, manifest


def publish(release, data, manifest, public_key):
    users = configuration()
    cli = shutil.which('supabase')
    command([cli, 'db', 'query', '--linked', '--project-ref', PROJECT,
             '--file', str(ROOT / 'tool/android_updates_storage.sql')])
    keys = json.loads(command([cli, 'projects', 'api-keys', '--project-ref', PROJECT, '--output', 'json']))
    key = next(item['api_key'] for item in keys if item['name'] == 'service_role')
    if json.loads(request(key, f'bucket/{BUCKET}'))['public']:
        raise RuntimeError('El bucket debe ser privado.')
    for user in users:
        latest = f'object/{BUCKET}/{user}/windows/latest.json'
        current = request(key, f'object/list/{BUCKET}', json.dumps({
            'prefix': f'{user}/windows/', 'search': 'latest.json',
        }).encode())
        if any(item['name'] == 'latest.json' for item in json.loads(current)):
            envelope = json.loads(request(key, latest))
            payload = b64decode(envelope['payload'])
            public_key.verify(b64decode(envelope['signature']), payload)
            if json.loads(payload) == release:
                continue
            if json.loads(payload)['buildNumber'] >= release['buildNumber']:
                raise RuntimeError('La versión publicada ya es igual o posterior.')
        path = f'{user}/{release["path"]}'
        immutable_upload(key, path, data, 'application/zip')
        if request(key, f'object/{BUCKET}/{path}') != data:
            raise RuntimeError('El ZIP publicado no coincide con el original.')
        request(key, latest, manifest, upsert=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--notes-file', type=Path, required=True)
    parser.add_argument('--publish', action='store_true')
    parser.add_argument('--skip-build', action='store_true')
    args = parser.parse_args()
    version, build = re.search(r'^version: (\d+\.\d+\.\d+)\+(\d+)$',
                               (ROOT / 'pubspec.yaml').read_text(encoding='utf-8'), re.M).groups()
    notes = args.notes_file.read_text(encoding='utf-8').strip()
    if not 0 < len(notes.encode('utf-16-le')) <= 20000 or not 0 < int(build) <= 65535:
        raise RuntimeError('Notas o número de compilación no válidos.')
    key = signing_key()
    if not args.skip_build:
        subprocess.run([shutil.which('flutter'), 'build', 'windows', '--release',
                        '--dart-define-from-file=.env'], cwd=ROOT, check=True)
    release, data, manifest = package(version, int(build), notes, key)
    print(f'Windows {version}+{build} preparado y firmado ({len(data)} bytes).')
    if args.publish:
        publish(release, data, manifest, key.public_key())
        print('Actualización publicada.')


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(f'Error: {error}', file=sys.stderr)
        raise SystemExit(1)
