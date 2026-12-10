"""Close-up of an area: classes (left) and connected areas (right). python crop.py <cont> <wx> <wy> <radius yd> <out>"""
import sys
import numpy as np
from PIL import Image
import grid
name, wx, wy, rad, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
h, cost, area = grid.load(name)
lab = np.load(r"D:/ai/navcache/%s/lab.npy" % name)
r, c = grid.cell_of(wx, wy)
k = int(rad / grid.CELL)
sl = (slice(r - k, r + k), slice(c - k, c + k))
cs = cost[sl]
img1 = np.zeros(cs.shape + (3,), np.uint8)
img1[cs == 0] = (200, 50, 40)
img1[(cs > 0) & (cs < 1.1)] = (70, 160, 70)
img1[(cs >= 1.2) & (cs < 1.3)] = (200, 190, 60)
img1[np.isclose(cs, 1.2)] = (120, 190, 230)
img1[cs >= 2] = (40, 100, 200)
lb = lab[sl]
sz = np.bincount(lb.ravel()); sz[0] = 0
rng = np.random.RandomState(1)
pal = rng.randint(60, 255, (lab.max() + 1, 3)).astype(np.uint8)
img2 = pal[lb]
img2[lb == 0] = (0, 0, 0)
img2[k - 1:k + 2, k - 1:k + 2] = (255, 255, 255)
img = np.concatenate([img1, np.full((cs.shape[0], 6, 3), 255, np.uint8), img2], axis=1)
Image.fromarray(img).resize((img.shape[1] * 3, img.shape[0] * 3), Image.NEAREST).save(out)
big = [(int(i), int(sz[i])) for i in np.argsort(-sz)[:6] if sz[i]]
print(out, "areas here:", big)
