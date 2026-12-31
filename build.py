#!/usr/bin/env python3
"""Assemble acidtest.asm into a 128K TI-ACID8.bin (16 banks, padded to 8K each)."""
import glob, os, re, subprocess, sys, tempfile

here = os.path.dirname(os.path.abspath(__file__))

# Where is xas99?  Pass its folder as an argument, or set XAS99 (folder or file).
XAS = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("XAS99", "xas99.py")
XAS = os.path.expanduser(XAS)
if os.path.isdir(XAS):
    XAS = os.path.join(XAS, "xas99.py")
    if not os.path.isfile(XAS):
        sys.exit(f"no xas99.py in {os.path.dirname(XAS)}")

NBANKS = 16

subprocess.run([sys.executable, os.path.join(here, "gen_expected.py")], check=True)

with tempfile.TemporaryDirectory() as tmp:
    cmd = ([sys.executable, XAS] if os.path.isfile(XAS) else [XAS])
    subprocess.run(cmd + ["-R", "-b", "-X", "--quiet-opts", os.path.join(here, "acidtest.asm"),
                          "-o", os.path.join(tmp, "acid.bin")], check=True)
    banks = []
    for n in range(NBANKS):
        files = [f for f in glob.glob(os.path.join(tmp, "*")) if re.search(rf"_b0*{n}(\D|$)", os.path.basename(f))]
        if not files:
            break
        data = open(files[0], "rb").read()
        if len(data) > 8192:
            sys.exit(f"bank {n} overflows 8K by {len(data) - 8192} bytes")
        print(f"bank {n}: {len(data):5d} bytes, {8192 - len(data):5d} free")
        banks.append(data.ljust(8192, b"\0"))

# Unused banks are copies of bank 0, so each still has the header and boot code
banks += [banks[0]] * (NBANKS - len(banks))
open(os.path.join(here, "TI-ACID8.bin"), "wb").write(b"".join(banks))
print("wrote TI-ACID8.bin")
# The RPK file needs to be manually packed
