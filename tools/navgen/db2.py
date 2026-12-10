"""A small WDC5 reader (enough for AreaTable): records as lists of field values; string fields resolved on request.

Usage: from db2 import read; rows = read(path)  -> {id: [values...]}, plus a str_at(row_ref) helper via read_full.
"""
import struct


def bits(data, off_bits, n):
    v = int.from_bytes(data[off_bits // 8: off_bits // 8 + (n + 7) // 8 + 1], "little")
    return (v >> (off_bits % 8)) & ((1 << n) - 1)


def read(path):
    b = open(path, "rb").read()
    assert b[:4] == b"WDC5"
    p = 4 + 4 + 128
    (rec_count, field_count, rec_size, str_size, _th, _lh, min_id, max_id, _loc, flags, id_index, total_fields,
     _bp, _lc, fsi_size, common_size, pallet_size, sec_count) = struct.unpack_from("<9IHH7I", b, p)
    p += struct.calcsize("<9IHH7I")
    secs = []
    for _ in range(sec_count):
        secs.append(struct.unpack_from("<Q8I", b, p))
        p += 40
    p += field_count * 4
    fsi = []
    for _ in range(fsi_size // 24):
        fsi.append(struct.unpack_from("<HHIIIII", b, p))
        p += 24
    pallet_at = p
    p += pallet_size
    common_at = p
    p += common_size
    # pallet/common blocks per field (in order)
    pal, com = {}, {}
    pa, ca = pallet_at, common_at
    for i, (ob, sb, extra, comp, a, bb, c) in enumerate(fsi):
        if comp in (3, 4):
            pal[i] = [struct.unpack_from("<I", b, pa + 4 * k)[0] for k in range(extra // 4)]
            pa += extra
        elif comp == 2:
            d = {}
            for k in range(extra // 8):
                rid, val = struct.unpack_from("<II", b, ca + 8 * k)
                d[rid] = val
            com[i] = (d, a)
            ca += extra
    rows = {}
    all_recs, strings = [], b""
    rec_base = 0
    for (tact, off, rc, ss, ore, idl, rel, omc, cpc) in secs:
        if rc == 0:
            continue
        q = off
        recs = b[q:q + rc * rec_size]
        q += rc * rec_size
        sblock = b[q:q + ss]
        q += ss
        ids = list(struct.unpack_from("<%dI" % rc, b, q)) if idl else None
        q += idl
        copies = [struct.unpack_from("<II", b, q + 8 * k) for k in range(cpc)]
        all_recs.append((recs, rc, ids, copies, len(strings), rec_base))
        strings += sblock
        rec_base += rc
    total_rec_bytes = rec_base * rec_size
    out = {}
    for recs, rc, ids, copies, sbase, rbase in all_recs:
        for r in range(rc):
            vals = []
            for i, (ob, sb, extra, comp, a, bb, c) in enumerate(fsi):
                if comp == 0:
                    v = bits(recs, r * rec_size * 8 + ob, sb)
                elif comp in (1, 5):
                    v = bits(recs, r * rec_size * 8 + ob, sb)
                    if comp == 5 and v >> (sb - 1):
                        v -= 1 << sb
                elif comp == 3:
                    v = pal[i][bits(recs, r * rec_size * 8 + ob, sb)]
                elif comp == 4:
                    v = pal[i][bits(recs, r * rec_size * 8 + ob, sb) * c]
                else:
                    v = None
                vals.append(v)
            rid = ids[r] if ids else vals[id_index]
            for i, (ob, sb, extra, comp, a, bb, c) in enumerate(fsi):
                if comp == 2:
                    vals[i] = com[i][0].get(rid, com[i][1])
            # a string field: offset from this field's place in the records to the string
            def s(i, vals=vals, r=r, rbase=rbase, ob=None):
                fob = fsi[i][0] // 8
                at = (rbase + r) * rec_size + fob + vals[i] - total_rec_bytes
                if at < 0 or at >= len(strings):
                    return None
                e = strings.index(b"\0", at)
                return strings[at:e].decode("utf-8", "replace")
            out[rid] = (vals, s)
        for new, old in copies:
            if old in out:
                out[new] = out[old]
    return out
