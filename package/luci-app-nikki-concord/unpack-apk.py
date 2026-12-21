#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Extract only the data segment of an upstream multi-member-gzip .apk.

Usage: unpack-apk.py PKG.apk DEST_DIR
The upstream pack.py writes: gzip(control.tar) || gzip(data.tar).
OpenWrt's own apk extract can do this too; this helper avoids host-tool coupling.
"""
import hashlib
import io
import os
import re
import sys
import tarfile
import zlib


def gzip_member(blob):
    dec = zlib.decompressobj(16 + zlib.MAX_WBITS)
    out = dec.decompress(blob)
    out += dec.flush()
    if not dec.eof:
        raise SystemExit("truncated gzip member")
    return out, dec.unused_data


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dest = sys.argv[1], os.path.abspath(sys.argv[2])
    blob = open(src, "rb").read()
    control_tar, rest = gzip_member(blob)
    if not rest:
        raise SystemExit("missing data gzip member")
    data_tar, trailing = gzip_member(rest)
    if trailing:
        raise SystemExit("unexpected trailing bytes after data member")
    with tarfile.open(fileobj=io.BytesIO(control_tar), mode="r:") as control:
        pkginfo = control.extractfile(".PKGINFO").read().decode()
    fields = {}
    for line in pkginfo.splitlines():
        if " = " in line:
            key, value = line.split(" = ", 1)
            fields.setdefault(key, []).append(value)
    if fields.get("pkgname") != ["luci-app-nikki-concord"]:
        raise SystemExit("unexpected pkgname: %r" % fields.get("pkgname"))
    want = fields.get("datahash", [""])[0]
    got = hashlib.sha256(rest).hexdigest()
    if got != want:
        raise SystemExit("datahash mismatch: %s != %s" % (got, want))
    total = 0
    os.makedirs(dest, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(data_tar), mode="r:") as data:
        for m in data:
            name = m.name
            if name.startswith("/") or any(p == ".." for p in name.split("/")):
                raise SystemExit("unsafe path: %s" % name)
            path = os.path.join(dest, name)
            if m.isdir():
                os.makedirs(path, exist_ok=True)
            elif m.issym():
                if os.path.isabs(m.linkname):
                    raise SystemExit("absolute symlink: %s" % name)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                os.symlink(m.linkname, path)
            elif m.isfile():
                os.makedirs(os.path.dirname(path), exist_ok=True)
                f = data.extractfile(m)
                with open(path, "wb") as out:
                    out.write(f.read())
                os.chmod(path, m.mode & 0o7777)
                total += m.size
            else:
                raise SystemExit("unsupported member type: %s" % name)
    if total != int(fields.get("size", ["-1"])[0]):
        raise SystemExit("size mismatch: %d != %s" % (total, fields["size"][0]))
    print("extracted %d bytes to %s" % (total, dest))


if __name__ == "__main__":
    main()
