"""Build the standalone four-state checkbox DDS from its editable RGBA atlas.

Requires Pillow. Tiles run left to right: normal (e), hover (h), checked (t),
disabled (d). Each 64x64 tile contains a 56x50 sprite at offset (4, 7).
"""
from pathlib import Path
import argparse
import struct

from PIL import Image


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=root / 'tools/assets/pf_irc_checkbox_states.png')
    parser.add_argument('--output', type=Path, default=root / 'gamedata/textures/ui/ui_pf_irc_checkboxes.dds')
    args = parser.parse_args()
    with Image.open(args.source) as image:
        atlas = image.convert('RGBA')
    if atlas.size != (256, 64):
        parser.error('The source atlas must be 256x64 pixels (four 64x64 state tiles).')

    # Uncompressed BGRA preserves alpha and the original sprite pixels. No mipmaps
    # are generated, so small UI widgets cannot blend neighboring states together.
    header = [124, 0x100F, atlas.height, atlas.width, atlas.width * 4, 0, 0] + [0] * 11
    header += [32, 0x41, 0, 32, 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000,
               0x1000, 0, 0, 0, 0]
    args.output.write_bytes(b'DDS ' + struct.pack('<31I', *header) + atlas.tobytes('raw', 'BGRA'))
    with Image.open(args.output) as rebuilt:
        if rebuilt.convert('RGBA').tobytes() != atlas.tobytes():
            raise RuntimeError('DDS pixel verification failed')
    print(f'Built {args.output.name}: 256x64 RGBA, four states, no mipmaps; pixels verified.')


if __name__ == '__main__':
    main()
