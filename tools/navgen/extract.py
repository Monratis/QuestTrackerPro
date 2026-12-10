"""Extract the root ADT terrain files of the two continents from the local WoW Forever install (CASC).

Not shipped with the addon. Uses the wow-ui-sim CLI's `casc extract-fdid`. Output goes to a cache folder outside
the repo (NAVGEN_CACHE, default D:/ai/navcache): <cache>/<continent>/<x>_<y>.adt, plus tiles.json listing
the tiles found in the continent's WDT (MAID chunk).

Usage: python tools/navgen/extract.py [continent ...]   (azeroth, kalimdor; default both)
"""
import json
import os
import struct
import subprocess
import sys

CLI = r"D:\ai\UI RENDERER\app\wow-ui-sim-v0.1.41-forever-windows-x86_64\wow-cli.exe"
CACHE = os.environ.get("NAVGEN_CACHE", r"D:\ai\navcache")
WDT = {"azeroth": 775971, "kalimdor": 782779}


def extract(fdid, out):
    if os.path.exists(out) and os.path.getsize(out) > 0:
        return True
    env = dict(os.environ, WOW_INSTALL_PATH=r"G:\World of Warcraft")
    r = subprocess.run([CLI, "casc", "extract-fdid", str(fdid), out], env=env, capture_output=True, text=True)
    return r.returncode == 0 and os.path.exists(out)


def chunks(data):
    i = 0
    while i + 8 <= len(data):
        tag = data[i:i + 4][::-1].decode("latin1")
        n = struct.unpack_from("<I", data, i + 4)[0]
        yield tag, data[i + 8:i + 8 + n]
        i += 8 + n


def tiles_of(wdt_path):
    data = open(wdt_path, "rb").read()
    tiles = []
    for tag, body in chunks(data):
        if tag == "MAID":
            for k in range(4096):
                root, obj0 = struct.unpack_from("<II", body, k * 32)
                if root:
                    # MAIN/MAID are indexed [y][x]
                    tiles.append({"x": k % 64, "y": k // 64, "root": root, "obj0": obj0})
    return tiles


def main(names):
    for name in names:
        folder = os.path.join(CACHE, name)
        os.makedirs(folder, exist_ok=True)
        wdt = os.path.join(folder, name + ".wdt")
        if not extract(WDT[name], wdt):
            sys.exit("could not extract the WDT of " + name)
        tiles = tiles_of(wdt)
        failed = 0
        for i, t in enumerate(tiles):
            out = os.path.join(folder, "%d_%d.adt" % (t["x"], t["y"]))
            if not extract(t["root"], out):
                failed += 1
            if t["obj0"] and not extract(t["obj0"], os.path.join(folder, "%d_%d_obj0.adt" % (t["x"], t["y"]))):
                failed += 1
            if i % 100 == 0:
                print(name, i, "/", len(tiles), flush=True)
        json.dump(tiles, open(os.path.join(folder, "tiles.json"), "w"))
        print(name, len(tiles), "tiles,", failed, "failed", flush=True)


if __name__ == "__main__":
    main(sys.argv[1:] or ["azeroth", "kalimdor"])
