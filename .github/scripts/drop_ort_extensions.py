"""Remove onnxruntime_extensions from a local copy of the ONNX Runtime Swift package.

Its zip lives on download.onnxruntime.ai, which (late 2026) serves a certificate
for another name and a file that does not match the pinned checksum, so Xcode
cannot resolve the package at all. Grimmic, through flutter_onnxruntime, only
uses the "onnxruntime" product, so the extensions are cut out instead of fetched.
"""
import re
import sys

path = sys.argv[1]
s = open(path).read()

cuts = [
    # the product
    r'\n\s*\.library\(name: "onnxruntime_extensions",[^)]*\),',
    # the wrapper target and its tests
    r'\n\s*\.target\(name: "OnnxRuntimeExtensions",.*?\]\),',
    r'\n\s*\.testTarget\(name: "OnnxRuntimeExtensionsTests",.*?\]\),',
    # the binary download, to the end of the file
    r'\nif let ext_pod_archive_path = .*\Z',
]
for pat in cuts:
    s, n = re.subn(pat, '', s, count=1, flags=re.S)
    if n != 1:
        sys.exit(f"pattern not found, the package changed: {pat}")

if "extensions" in s.replace("onnxruntime-extensions", ""):
    left = [l for l in s.splitlines() if "xtensions" in l]
    sys.exit("extensions still mentioned:\n" + "\n".join(left))
open(path, "w").write(s + "\n")
print("onnxruntime_extensions removed from", path)
