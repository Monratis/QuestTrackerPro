"""Picture of the connected walkable areas: python comps_png.py <continent> <out.png> (the 8 biggest in colours)."""
import sys
import numpy as np
from PIL import Image
name, out = sys.argv[1], sys.argv[2]
lab = np.load(r"D:/ai/navcache/%s/lab.npy" % name)
sz = np.bincount(lab.ravel())
sz[0] = 0
order = np.argsort(-sz)[:8]
pal = [(230, 60, 60), (60, 160, 230), (240, 200, 40), (160, 80, 220), (60, 200, 120), (240, 130, 30), (240, 120, 200), (120, 220, 220)]
img = np.zeros(lab.shape + (3,), np.uint8)
img[lab > 0] = (110, 110, 110)
for k, i in enumerate(order):
    img[lab == i] = pal[k]
ys, xs = np.nonzero(lab)
img = img[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
Image.fromarray(img[::4, ::4]).save(out)
print(out, img.shape)
