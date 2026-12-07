"""Bundle Android SDK aapt2 for Windows; generated binaries stay untracked."""
import os
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def build():
    sdk = Path(os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
               or Path.home() / 'AppData/Local/Android/Sdk')
    tools = sorted(sdk.glob('build-tools/*/aapt2.exe'),
                   key=lambda p: tuple(int(n) for n in p.parent.name.split('.')))
    if not tools:
        raise RuntimeError('构建 Windows 应用目录需要 Android SDK Build Tools (aapt2)')
    target = ROOT / 'assets/generated'
    target.mkdir(parents=True, exist_ok=True)
    for name in ['aapt2.exe', 'libwinpthread-1.dll', 'NOTICE.txt']:
        source = tools[-1].parent / name
        if not source.is_file():
            raise RuntimeError(f'Android SDK Build Tools 缺少 {name}')
        destination = target / name
        if not destination.exists() or source.stat().st_mtime >= destination.stat().st_mtime:
            shutil.copyfile(source, destination)
    (target / 'app_catalog.jar').unlink(missing_ok=True)


if __name__ == '__main__':
    build()
