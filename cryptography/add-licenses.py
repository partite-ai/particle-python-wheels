"""add-licenses.py DIST_INFO NAME FILE... — add license files to an unpacked wheel.

Copies each FILE into DIST_INFO/licenses/NAME/ and lists it as a
License-File in DIST_INFO/METADATA (PEP 639), after the header fields
upstream's build wrote. `wheel pack` then regenerates RECORD.

The cryptography wheel needs this for AWS-LC, which we link into its
module: maturin packages cryptography's own license files but knows
nothing of the library underneath.
"""

import os
import shutil
import sys

dist_info, name, files = sys.argv[1], sys.argv[2], sys.argv[3:]
dest = os.path.join(dist_info, "licenses", name)
os.makedirs(dest, exist_ok=True)
fields = []
for f in files:
    shutil.copy(f, dest)
    fields.append(f"License-File: {name}/{os.path.basename(f)}\n")

meta = os.path.join(dist_info, "METADATA")
text = open(meta, encoding="utf-8").read()
# The header ends at the first blank line; the description follows.
head, sep, body = text.partition("\n\n")
open(meta, "w", encoding="utf-8").write(head + "\n" + "".join(fields).rstrip("\n") + sep + body)
