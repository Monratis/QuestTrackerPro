# the small "upgrades" arrow of the tracker's title bar (white, tinted in game)
from PIL import Image, ImageDraw
S, W = 8, 32
img = Image.new("RGBA", (W * S, W * S), (255, 255, 255, 0))
d = ImageDraw.Draw(img)
pts = [(16, 3), (28, 16), (20.5, 16), (20.5, 29), (11.5, 29), (11.5, 16), (4, 16)]
d.polygon([(x * S, y * S) for x, y in pts], fill=(255, 255, 255, 255))
small = img.resize((W, W), Image.LANCZOS)
a = small.getchannel("A")
out = Image.new("RGBA", (W, W), (255, 255, 255, 0))
out.putalpha(a)
out.save("Media/UpArrow.tga")
