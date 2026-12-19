"""Score every saved transcript with asr_test.py's own key list (49 items), Hindi voice only."""
import json, re, glob, pathlib
here = pathlib.Path(__file__).parent; src = (here/"asr_test.py").read_text()
exec(src[src.index("KEY = "):src.index("res = {}")]); rows = json.loads((here/"meeting.json").read_text()); A = {}
for f in glob.glob(str(here/"out_asr_*.json")): A.update(json.load(open(f)))
for name in sorted(k for k in A if "/lekha/" in k):
    h = n = e = w = 0
    for r, t in zip(rows, A[name]):
        R, H = tok(r[3]), tok(t); e += wer(R, H); w += len(R)
        for k in KEY:
            a = k.split("|")
            if any(x in R for x in a): n += 1; h += any(x in H for x in a)
    print(f"{name:34} {h}/{n} {h/n:4.0%}  WER {e/w:.0%}")
