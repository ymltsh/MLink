"""从项目 Logo 生成应用图标；开发时需要 Pillow，不参与应用运行。"""
from pathlib import Path
from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[1]


def build():
    source = Image.open(ROOT / 'assets/branding/logo_source.png').convert('RGBA')
    # 仅裁掉原稿画布留白，保持图案、配色、描边和阴影。
    transparent = source.getextrema()[3][0] < 255
    if transparent:
        bounds = source.getchannel('A').getbbox()
    else:
        background = Image.new('RGB', source.size, source.convert('RGB').getpixel((0, 0)))
        difference = ImageChops.difference(source.convert('RGB'), background)
        bounds = difference.convert('L').point(lambda value: 255 if value > 8 else 0).getbbox()
    if bounds is None:
        raise ValueError('Logo 画布中未找到图案')
    artwork = source.crop(bounds)
    edge = max(artwork.size)
    size = round(edge * 1.08)
    logo = Image.new('RGBA', (size, size), (255, 255, 255, 0) if transparent else 'white')
    logo.alpha_composite(artwork, ((size - artwork.width) // 2, (size - artwork.height) // 2))
    logo = logo.resize((512, 512), Image.Resampling.LANCZOS)
    logo.save(ROOT / 'assets/branding/logo.png')
    logo.save(ROOT / 'windows/runner/resources/app_icon.ico',
              sizes=[(n, n) for n in (16, 24, 32, 48, 64, 128, 256)])
    android = ROOT / 'android/app/src/main/res'
    for density, pixels in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]:
        target = android / f'mipmap-{density}/ic_launcher.png'
        target.parent.mkdir(parents=True, exist_ok=True)
        logo.resize((pixels, pixels), Image.Resampling.LANCZOS).save(target)
    foreground = Image.new('RGBA', (432, 432))
    foreground.alpha_composite(logo.resize((288, 288), Image.Resampling.LANCZOS), (72, 72))
    target = android / 'drawable-nodpi/ic_launcher_foreground.png'
    target.parent.mkdir(parents=True, exist_ok=True)
    foreground.save(target)
    print('已生成 Android、Windows 与应用内 Logo。')


if __name__ == '__main__':
    build()
