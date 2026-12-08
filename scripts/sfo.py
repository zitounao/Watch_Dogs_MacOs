# SPDX-License-Identifier: GPL-2.0-or-later
# Prints TITLE_ID, APP_VER and TITLE of a PS4 param.sfo, tab-separated.
import struct, sys

data = open(sys.argv[1], "rb").read()
magic, _ver, key_off, val_off, count = struct.unpack_from("<4sIIII", data, 0)
if magic != b"\0PSF":
    sys.exit("not a param.sfo")
vals = {}
for i in range(count):
    k_off, fmt, length, _max, d_off = struct.unpack_from("<HHIII", data, 20 + 16 * i)
    key = data[key_off + k_off:data.index(b"\0", key_off + k_off)].decode()
    raw = data[val_off + d_off:val_off + d_off + length]
    vals[key] = struct.unpack("<I", raw[:4])[0] if fmt == 0x0404 else raw.rstrip(b"\0").decode("utf-8", "replace")
print("\t".join(str(vals.get(k, "")) for k in ("TITLE_ID", "APP_VER", "TITLE")))
