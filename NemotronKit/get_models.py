"""Download the two models (865 MB) from Hugging Face to this Mac and check every file. Never ship this in the app. usage: python3 get_models.py [folder, default ./models]"""
import concurrent.futures as cf, hashlib, json, os, pathlib, subprocess, sys, time
OUT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "models"); H = "https://huggingface.co"
A, D = "FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML", "FluidInference/nemotron-3-diarization-coreml"
tree = lambda r: [x for x in json.loads(subprocess.run(["curl","-sSL","--max-time","30",f"{H}/api/models/{r}/tree/main?recursive=true"],capture_output=True,check=True).stdout) if x["type"]=="file"]
jobs = []
for x in tree(A):
    p = x["path"]; v = "multilingual/1120ms/"; e = "encoder-v2/1120ms/encoder_v2.mlmodelc/"
    if p.startswith(v) and not p.startswith(v + "encoder.mlmodelc"): jobs.append((A, x, OUT / "asr" / p[len(v):]))
    if p.startswith(e): jobs.append((A, x, OUT / "asr/encoder_v2.mlmodelc" / p[len(e):]))
for x in tree(D):
    p = x["path"]
    if p.startswith("monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/") or p in ("pre_encode_proj_t.bin", "learnable_sil_emb.bin", "config.json"): jobs.append((D, x, OUT / "diar" / p.removeprefix("monolithic/v2/")))
tot = sum(j[1]["size"] for j in jobs); print(len(jobs), "files", round(tot / 1e6), "MB", flush=True)
if tot > 890e6: sys.exit("the files on Hugging Face changed size; stop and check")
def part(u, f, a, b):
    for _ in range(400):
        have = f.stat().st_size if f.exists() else 0
        if have >= b - a + 1: return
        with open(f, "ab") as o: subprocess.run(["curl","-sSL","--connect-timeout","20","--speed-limit","1000","--speed-time","30","-r",f"{a+have}-{b}",u], stdout=o, stderr=subprocess.DEVNULL)
        time.sleep(1.5)
    raise RuntimeError(f"gave up on {f}")
def get(j):
    r, x, f = j; f.parent.mkdir(parents=True, exist_ok=True); n = x["size"]; u = f"{H}/{r}/resolve/main/{x['path']}"; want = x.get("lfs", {}).get("oid")
    digest = lambda b: hashlib.sha256(b).hexdigest() if want else hashlib.sha1(b"blob %d\0" % n + b).hexdigest()
    if f.exists() and f.stat().st_size == n and digest(f.read_bytes()) == (want or x["oid"]): return   # already have it
    if n > 50e6:
        k = 5; s = -(-n // k); P = [(f.with_name(f"{f.name}.p{i}"), i * s, min(n, (i + 1) * s) - 1) for i in range(k)]
        with cf.ThreadPoolExecutor(k) as ex: list(ex.map(lambda q: part(u, *q), P))
        with open(f, "wb") as o:
            for q, _, _ in P: o.write(q.read_bytes()); q.unlink()
    elif n: subprocess.run(["curl","-sSL","--retry","30","--retry-all-errors","--retry-delay","3","-o",str(f),u], check=True)
    else: f.touch()
    b = f.read_bytes(); assert len(b) == n, (f, len(b), n)
    got = digest(b)
    assert got == (want or x["oid"]), f"CHECKSUM_BAD {f}"
t = time.time()
with cf.ThreadPoolExecutor(4) as ex: list(ex.map(get, sorted(jobs, key=lambda j: -j[1]["size"])))
print("ALL_CHECKSUMS_OK", round(time.time() - t), "s")
