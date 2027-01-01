"""Hash gate for a registry entry with overlay files and patches, read from git show <rev>: bytes (not
the working tree). Copied from the xz probe, its code unchanged (xz took it from the snappy probe);
the HDF5 probe took it from there, and netcdf-c, which has both overlay files and patches, from HDF5's.
Checks: the archive's integrity against source.json; each listed overlay file's and patch's hash;
overlay files and patches on disk == listed; the registry MODULE.bazel equals the archive's after
the overlay files are laid in and every listed patch is applied in order with patch -p1 --fuzz=0;
nothing changed since the base outside modules/<mod>/; no uncommitted change.
usage: hashgate.py <registry> <module> <version> <base> <archive> [rev]"""
import base64, hashlib, io, json, os, subprocess, sys, tarfile, tempfile
reg, mod, ver, base, archive = sys.argv[1:6]; rev = sys.argv[6] if len(sys.argv) > 6 else "HEAD"
d = f"modules/{mod}/{ver}"
def show(path): return subprocess.run(["git", "-C", reg, "show", f"{rev}:{path}"], capture_output=True, check=True).stdout
def sri(b, algo="sha256"): return f"{algo}-" + base64.b64encode(hashlib.new(algo, b).digest()).decode()
fails = 0
src = json.loads(show(f"{d}/source.json"))
a = open(archive, "rb").read(); got = sri(a, src["integrity"].split("-")[0])
print(("OK  " if got == src["integrity"] else "FAIL") + f" archive {got}"); fails += got != src["integrity"]
ov = src.get("overlay", {})
ovdisk = set(subprocess.run(["git", "-C", reg, "ls-tree", "-r", "--name-only", f"{rev}:{d}/overlay"], capture_output=True, text=True).stdout.split())
for n in sorted(ovdisk - set(ov)): print(f"FAIL overlay/{n} not listed"); fails += 1
for n in sorted(set(ov) - ovdisk): print(f"FAIL overlay/{n} listed, missing"); fails += 1
listed = src.get("patches", {})
disk = set(subprocess.run(["git", "-C", reg, "ls-tree", "--name-only", f"{rev}:{d}/patches"], capture_output=True, text=True).stdout.split())
for n in sorted(disk - set(listed)): print(f"FAIL patches/{n} not listed"); fails += 1
for n in sorted(set(listed) - disk): print(f"FAIL patches/{n} listed, missing"); fails += 1
with tempfile.TemporaryDirectory() as t:
    tarfile.open(fileobj=io.BytesIO(a)).extractall(t, filter="data")
    root = os.path.join(t, src["strip_prefix"])
    for n, want in ov.items():
        if n not in ovdisk: continue
        b = show(f"{d}/overlay/{n}"); g = sri(b, want.split("-")[0])
        print(("OK  " if g == want else "FAIL") + f" overlay/{n} {g}"); fails += g != want
        os.makedirs(os.path.dirname(os.path.join(root, n)) or root, exist_ok=True); open(os.path.join(root, n), "wb").write(b)
    for n, want in listed.items():
        if n not in disk: continue
        b = show(f"{d}/patches/{n}"); g = sri(b, want.split("-")[0])
        print(("OK  " if g == want else "FAIL") + f" {n} {g}"); fails += g != want
        r = subprocess.run(["patch", "-p%d" % src.get("patch_strip", 0), "--fuzz=0", "-s"], input=b, cwd=root, capture_output=True)
        if r.returncode: print(f"FAIL {n} does not apply: {r.stdout.decode()}{r.stderr.decode()}"); fails += 1
    same = open(os.path.join(root, "MODULE.bazel"), "rb").read() == show(f"{d}/MODULE.bazel")
    print(f"registry MODULE.bazel equals the patched archive's: {same}"); fails += not same
files = subprocess.run(["git", "-C", reg, "diff", "--name-only", f"{base}..{rev}"], capture_output=True, text=True).stdout.split()
out = [f for f in files if not f.startswith(f"modules/{mod}/")]
print(f"scope: {len(files)} paths changed since {base[:8]}, outside modules/{mod}/: {out}"); fails += bool(out)
dirty = subprocess.run(["git", "-C", reg, "status", "--porcelain"], capture_output=True, text=True).stdout.splitlines()
print(f"uncommitted changes: {len(dirty)}"); fails += bool(dirty)
print("RESULT", "PASS" if not fails else f"FAIL ({fails})"); sys.exit(1 if fails else 0)
