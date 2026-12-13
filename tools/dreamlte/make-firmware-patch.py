#!/usr/bin/env python3
"""Turn the two Wi-Fi blobs into the SweetWiFiBlob.h patch.

The BCM4361 station firmware and the board NVRAM are Broadcom's binaries
and are deliberately not in git (firmware/dream2lte/.gitignore).  The xnu
workflow downloads them from the `fw-dream2lte` release and runs this
script, which writes a unified diff that creates
iokit/Kernel/arm/SweetWiFiBlob.h in the xnu tree.  The diff is then
applied by build.sh exactly like every other Sweet patch, so the source
that ends up in the build tree is self-contained and the blobs never
touch the repository.

Usage: make-firmware-patch.py FW NVRAM OUT.patch
"""

import sys

HEADER = "iokit/Kernel/arm/SweetWiFiBlob.h"


def blob_lines(name, data):
    out = ["static const unsigned char %s[] = {" % name]
    for i in range(0, len(data), 16):
        chunk = data[i:i + 16]
        out.append("\t" + ", ".join("0x%02x" % b for b in chunk) + ",")
    out.append("};")
    out.append("static const unsigned int %s_len = %u;" % (name, len(data)))
    out.append("")
    return out


def main():
    if len(sys.argv) != 4:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: make-firmware-patch.py FW NVRAM OUT.patch", file=sys.stderr)
        return 2

    with open(sys.argv[1], "rb") as f:
        fw = f.read()
    with open(sys.argv[2], "rb") as f:
        nvram = f.read()
    if not fw:
        print("empty firmware", file=sys.stderr)
        return 1

    body = [
        "/* Generated at build time from the fw-dream2lte release assets.",
        " * Not in git: these are Broadcom's binaries. */",
        "",
    ]
    body += blob_lines("sweet_fw_blob", fw)
    body += blob_lines("sweet_nvram_blob", nvram)
    if body[-1] == "":
        body.pop()

    out = [
        "diff --git a/%s b/%s" % (HEADER, HEADER),
        "new file mode 100644",
        "--- /dev/null",
        "+++ b/%s" % HEADER,
        "@@ -0,0 +1,%d @@" % len(body),
    ]
    out += ["+" + line for line in body]

    with open(sys.argv[3], "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")

    print("%s: %d bytes firmware, %d bytes NVRAM, %d lines"
          % (sys.argv[3], len(fw), len(nvram), len(body)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
