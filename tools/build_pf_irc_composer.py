"""Extend the existing controls atlas using its own button frames (Pillow build tool)."""
from pathlib import Path
import argparse
import struct
from PIL import Image, ImageDraw, ImageStat

root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument("--output", type=Path, default=root / "gamedata/textures/ui/ui_pf_irc_controls.dds")
parser.add_argument("--preview", type=Path)
parser.add_argument("--background", type=Path, default=root / "tools/assets/pf_irc_button_fill.png")
parser.add_argument("--menu-background", choices=("provided", "flat", "legacy"), default="provided")
args = parser.parse_args()
source = Image.open(root / "gamedata/textures/ui/ui_pf_irc_controls.dds").convert("RGBA")
original = source.crop((0, 0, 1024, 64))
atlas = Image.new("RGBA", (1024, 512))
atlas.paste(original, (0, 0))
background = Image.open(args.background).convert("RGB") if args.background.is_file() else None
neutral = round(sum(ImageStat.Stat(background).mean) / 3) if background else 20

def frame(state, width, surface="provided"):
    tile = original.crop((640 + state * 32, 32, 672 + state * 32, 64))
    if surface != "legacy" and background is not None:
        result = Image.new("RGBA", (width, 32))
        bw, bh = background.size
        for y in range(32):
            for x in range(width):
                if min(x, width-1-x, y, 31-y) < 4:
                    sx = x if x < 4 else 31-(width-1-x) if x >= width-4 else 16
                    r,g,b,a = tile.getpixel((sx,y))
                    gray = round((r+g+b)/3)
                    result.putpixel((x,y),(gray,gray,gray,a))
                else:
                    sx = x % (2*bw)
                    if sx >= bw: sx = 2*bw-1-sx
                    sy = (y + max(0,(bh-32)//2)) % bh
                    rgb = background.getpixel((sx,sy)) if surface == "provided" else (neutral,)*3
                    # Darken only the interior; keep the sampled bevel intact.
                    delta = (0,8,-3,0)[state]
                    factor = 0.43 if state == 3 else 0.65
                    result.putpixel((x,y),tuple(max(0,min(255,round(c*factor)+delta)) for c in rgb)+(255,))
        return result
    # Keep the original frame/bevel. Fill only the glyph's interior from a
    # glyph-free patch of the same button, retaining its grain and state tint.
    patch = tile.crop((5, 5, 11, 11))
    for y in range(5, 27):
        for x in range(5, 27):
            tile.putpixel((x, y), patch.getpixel(((x-5) % 6, (y-5) % 6)))
    if width == 32:
        return tile
    result = Image.new("RGBA", (width, 32))
    result.paste(tile.crop((0, 0, 5, 32)), (0, 0))
    result.paste(tile.crop((27, 0, 32, 32)), (width-5, 0))
    result.paste(tile.crop((5, 0, 27, 32)).resize((width-10, 32), Image.Resampling.NEAREST), (5, 0))
    return result

tones = ((170, 170, 170, 255), (225, 225, 225, 255), (230, 174, 65, 255), (82, 82, 82, 255))
for state, tone in enumerate(tones):
    square = frame(state, 32)
    glyph = Image.new("RGBA", (128, 128))
    draw = ImageDraw.Draw(glyph)
    draw.line((21*4, 9*4, 11*4, 23*4), fill=tone, width=8)
    square.alpha_composite(glyph.resize((32, 32), Image.Resampling.LANCZOS))
    atlas.paste(square, (state*32, 64))
    wide = frame(state, 72)
    glyph = Image.new("RGBA", (72*4, 32*4))
    draw = ImageDraw.Draw(glyph)
    draw.line([(48*4, 9*4), (48*4, 19*4), (25*4, 19*4)], fill=tone, width=8, joint="curve")
    draw.line([(31*4, 13*4), (25*4, 19*4), (31*4, 25*4)], fill=tone, width=8, joint="curve")
    wide.alpha_composite(glyph.resize((72, 32), Image.Resampling.LANCZOS))
    atlas.paste(wide, (128+state*72, 64))
    atlas.paste(frame(state, 256, args.menu_background), (state*256, 96))
    atlas.paste(frame(state, 192), (state*192, 128))
    atlas.paste(frame(state, 128), (state*128, 160))
    atlas.paste(frame(state, 96), (512+state*96, 160))
    atlas.paste(frame(state, 150), (416+state*150, 64))


composer_relief = Image.open(root / "tools/assets/pf_irc_composer_relief.png").convert("RGBA")


def composer_surface(state, width):
    """DDS-derived hover capped at #777677; pressed is a black shadow only."""
    result = Image.new("RGBA", (width, 32))
    if state not in (1, 2):
        return result
    top = 0 if state == 1 else 80
    tile = composer_relief.crop((0, top, 316, top+80))
    # Preserve the broad edge gradients when fitting the small toolbar cells.
    source_x, source_y = (0, 32, 284, 316), (0, 16, 64, 80)
    target_x, target_y = (0, 8, width-8, width), (0, 6, 26, 32)
    for row in range(3):
        for col in range(3):
            patch = tile.crop((source_x[col], source_y[row], source_x[col+1], source_y[row+1]))
            size = (target_x[col+1]-target_x[col], target_y[row+1]-target_y[row])
            result.paste(patch.resize(size, Image.Resampling.BILINEAR), (target_x[col], target_y[row]))
    limit = (119, 118, 119)
    for y in range(32):
        for x in range(width):
            r, g, b, a = result.getpixel((x, y))
            if x in (0, width-1) or y in (0, 31):
                result.putpixel((x, y), (0, 0, 0, 0))
            elif state == 1:
                luminance = (r+g+b) / (3*255)
                result.putpixel((x, y), tuple(round(c*luminance) for c in limit) + (round(a*0.70),))
            else:
                result.putpixel((x, y), (0, 0, 0, min(160, round(a*1.5))))
    return result


emoji_source = Image.open(root / "gamedata/textures/ui/ui_pf_irc_emoji_toggle.dds").convert("RGBA")
for state, tone in enumerate(tones):
    pressed = 1 if state == 2 else 0
    # These sprites match the screen aspect of 24x32, 36x32 and 30x32 widgets.
    for name, width, start in (("commands", 32, 0), ("send", 48, 128),
                               ("emoji", 40, 320), ("layout", 40, 480)):
        tile = composer_surface(state, width)
        if name == "emoji":
            icon = emoji_source.crop((state*32, 0, state*32+32, 32))
            tile.alpha_composite(icon, ((width-32)//2+pressed, pressed))
        elif name != "layout":
            glyph = Image.new("RGBA", (width*4, 32*4))
            draw = ImageDraw.Draw(glyph)
            if name == "commands":
                draw.line((21*4, 9*4, 11*4, 23*4), fill=tone, width=8)
            else:
                center = width//2
                draw.line([((center+10)*4, 8*4), ((center+10)*4, 18*4),
                           ((center-10)*4, 18*4)], fill=tone, width=8, joint="curve")
                draw.line([((center-4)*4, 12*4), ((center-10)*4, 18*4),
                           ((center-4)*4, 24*4)], fill=tone, width=8, joint="curve")
            tile.alpha_composite(glyph.resize((width, 32), Image.Resampling.LANCZOS),
                                 (pressed, pressed))
        atlas.paste(tile, (start+state*width, 192))

# Temporary-channel buttons retain their own aspect ratio. Registration is
# a text link; narrower sign-in frames occupy the unused part of row 64.
for state in range(4):
    atlas.paste(frame(state, 188), (state*188, 224))
    atlas.paste(frame(state, 240), (state*240, 256))
    atlas.paste(frame(state, 160), (state*160, 288))

assert atlas.crop((0, 0, 1024, 64)).tobytes() == original.tobytes(), "Existing atlas pixels changed"
header = [124, 0x100F, atlas.height, atlas.width, atlas.width*4, 0, 0] + [0]*11
header += [32, 0x41, 0, 32, 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000, 0x1000, 0, 0, 0, 0]
args.output.write_bytes(b'DDS ' + struct.pack('<31I', *header) + atlas.tobytes('raw', 'BGRA'))
if args.preview:
    atlas.save(args.preview)
print("Extended controls atlas: 1024x512; existing 1024x64 pixels preserved.")
