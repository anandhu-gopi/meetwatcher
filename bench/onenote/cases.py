"""Build one-note test cases: what NoteFinder finds in each meeting, plus everyday talk that should be rejected. Reads dump (NoteFinder CLI) path from argv."""
import glob, json, pathlib, random, re, subprocess, sys
R = pathlib.Path(__file__).resolve().parents[2]; rows = json.load(open(R / "bench/meeting.json")); S = {}
for f in glob.glob(str(R / "bench/out_asr_*.json")): S.update(json.load(open(f)))
sec = lambda t: int(t[:2]) * 60 + int(t[3:])
def practice(name, texts): return {"id": name, "lines": [{"start": sec(r[0]), "speaker": r[1], "text": t} for r, t in zip(rows, texts)]}
nemo = next(k for k in sorted(S) if k.startswith("nemotron-base_hi/") and k.endswith("/lekha/clean")); print("nemotron text from", nemo, file=sys.stderr)
M = [practice("practice-exact", [r[3] for r in rows]), practice("practice-akshar", S["akshar-v4/lekha/clean"]), practice("practice-nemotron", S[nemo])]
for s in json.load(open(R / "testset/truth.json"))["sessions"]:
    L = [{"start": t["start"], "speaker": t["speaker"], "text": re.sub(r"\s+", " ", re.sub(r"\([^)]*\)|\[[^\]]*\]|<[^>]*>", "", t["text"])).strip()} for t in s["turns"]]
    M.append({"id": s["id"], "lines": [l for l in L if len(l["text"]) > 1]})
found = json.loads(subprocess.run([sys.argv[1]], input=json.dumps(M), capture_output=True, text=True, check=True).stdout)
by = {m["id"]: m for m in M}; cases = []
def ctx(m, i): return m["lines"][max(0, i - 2):i + 3], min(i, 2)
for f in found:
    m = by[f["meeting"]]; i = next((i for i, l in enumerate(m["lines"]) if f["q"].split()[0] in l["text"] and f["q"] in l["text"] and int(l["start"]) == sec(f["ts"])), None)
    if i is None: i = next(i for i, l in enumerate(m["lines"]) if f["q"] in l["text"])
    L, k = ctx(m, i); cases.append({"meeting": f["meeting"], "kind": f["kind"], "q": f["q"], "clean": f["text"], "owner": f.get("owner"), "due": f.get("due"), "lines": L, "at": k, "real": f["meeting"].startswith("practice"), "from": "finder"})
random.seed(7); pool = [(m, i) for m in M[3:] for i, l in enumerate(m["lines"]) if 5 <= len(l["text"].split()) <= 30]
for n, (m, i) in enumerate(random.sample(pool, 30)):
    L, k = ctx(m, i); cases.append({"meeting": m["id"], "kind": ("action", "decision", "question")[n % 3], "q": m["lines"][i]["text"], "clean": m["lines"][i]["text"], "owner": None, "due": None, "lines": L, "at": k, "real": False, "from": "random talk"})
json.dump(cases, open(R / "bench/onenote/cases.json", "w"), ensure_ascii=False, indent=1)
for c in cases:
    if c["from"] == "finder": print(c["meeting"], "|", c["kind"], "|", c["owner"], "|", c["due"], "|", c["q"][:110])
print(len(cases), "cases;", sum(c["real"] for c in cases), "real")
