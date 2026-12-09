"""Verify the prebuilt device-side Agent without requiring Android build tools."""
import hashlib
import json
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def verify():
    apk = ROOT / 'assets/generated/mlink-agent.apk'
    metadata = ROOT / 'assets/generated/mlink-agent.json'
    manifest = json.loads(metadata.read_text(encoding='utf-8'))
    if manifest.get('protocol') != 1 or not re.fullmatch(r'\d+\.\d+\.\d+', str(manifest.get('version', ''))):
        raise ValueError('Bundled Agent protocol or version is invalid')
    content = apk.read_bytes()
    if not content or len(content) != manifest.get('size'):
        raise ValueError('Bundled Agent size does not match its manifest')
    if hashlib.sha256(content).hexdigest() != manifest.get('sha256'):
        raise ValueError('Bundled Agent SHA256 does not match its manifest')
    with zipfile.ZipFile(apk) as archive:
        if not archive.read('classes.dex').startswith(b'dex\n'):
            raise ValueError('Bundled Agent does not contain valid DEX bytecode')
    print(f"Bundled Agent verified: {manifest['version']}, {len(content)} bytes")


if __name__ == '__main__':
    verify()
