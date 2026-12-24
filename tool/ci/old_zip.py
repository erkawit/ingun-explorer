"""old_zip.py FILE makes a ZIP the way old Windows did, with Thai names in code page 874."""
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("XXXXXX/XXXXXX1.txt", "x")
    z.writestr("XXXXXX/b.txt", "x")
with open(sys.argv[1], "rb") as f:
    made = f.read()
with open(sys.argv[1], "wb") as f:
    f.write(made.replace(b"XXXXXX", "รายงาน".encode("cp874")))
