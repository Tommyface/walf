import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description='从统一图形生成澜影平台资源；需要 Pillow。')
parser.add_argument('--output', type=Path, default=root)
options = parser.parse_args()
output = options.output
icon = Image.new('RGB', (1024, 1024), '#101114')
draw = ImageDraw.Draw(icon)
draw.rounded_rectangle((110, 110, 914, 914), radius=236, fill='#FF765F')
draw.polygon([(418, 303), (418, 721), (734, 512)], fill='white')

def save(image, name):
    destination = output / name
    destination.parent.mkdir(parents=True, exist_ok=True)
    image.save(destination)

contents = json.loads((root / 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json').read_text())
for entry in contents['images']:
    if 'filename' in entry:
        size = round(float(entry['size'].split('x')[0]) * float(entry['scale'].rstrip('x')))
        save(icon.resize((size, size), Image.Resampling.LANCZOS),
             'ios/Runner/Assets.xcassets/AppIcon.appiconset/' + entry['filename'])
save(icon.resize((256, 256), Image.Resampling.LANCZOS), 'windows/runner/resources/app_icon.ico')
