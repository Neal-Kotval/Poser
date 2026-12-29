"""Draws the seamless paper texture behind the profile page: light and dark specks with fibers, 240 pt at 3x."""
import math, random, sys
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageStat

SIDE = 720
random.seed(4)


def seamless(tile, blur):
    wide = Image.new("L", (SIDE * 3, SIDE * 3))
    for x in range(3):
        for y in range(3):
            wide.paste(tile, (x * SIDE, y * SIDE))
    return wide.filter(ImageFilter.GaussianBlur(blur)).crop((SIDE, SIDE, SIDE * 2, SIDE * 2))


fibers = Image.new("L", (SIDE, SIDE), 128)
draw = ImageDraw.Draw(fibers)
for _ in range(260):
    x, y, turn, length = random.randrange(SIDE), random.randrange(SIDE), random.random() * math.tau, random.randint(12, 40)
    shade = random.choice([96, 160])
    for dx in (-SIDE, 0, SIDE):
        for dy in (-SIDE, 0, SIDE):
            draw.line([x + dx, y + dy, x + dx + length * math.cos(turn), y + dy + length * math.sin(turn)], fill=shade, width=2)

total = Image.new("L", (SIDE, SIDE), 128)
for layer, strength in [(seamless(Image.effect_noise((SIDE, SIDE), 100), 1.2), 15), (seamless(Image.effect_noise((SIDE, SIDE), 100), 3), 10),
                        (seamless(fibers, 1.6), 5)]:
    stat = ImageStat.Stat(layer)
    mean, scale = stat.mean[0], strength / stat.stddev[0]
    total = ImageChops.add(total, layer.point(lambda v: max(0, min(255, round(128 + (v - mean) * scale)))), offset=-128)

specks = Image.merge("LA", (total.point(lambda v: 255 if v > 128 else 0), total.point(lambda v: min(255, abs(v - 128) // 3 * 6))))
specks.save(sys.argv[1], optimize=True)
