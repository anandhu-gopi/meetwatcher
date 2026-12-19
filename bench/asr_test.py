"""Transcribe synthetic clips; score the words that matter (names, numbers, dates). usage: asr_test.py <model> (run one process per model)"""
import os; os.environ.update(CACTUS_TELEMETRY="0", NEEDLE_TELEMETRY="0", DO_NOT_TRACK="1")
import json, sys, time, pathlib, wave, re
from cactus import Whistle
here = pathlib.Path(__file__).parent
rows = json.loads((here / "meeting.json").read_text())
KEY = ["प्रिया|priya","राहुल|rahul","नेहा|neha","विक्रम|vikram","पंद्रह|15|fifteen","बाईस|बाइस|22","दो","लाख","पचास","हज़ार|हजार","पांच|पाँच","सौ","march|मार्च",
       "friday|फ्राइडे","शुक्रवार","wednesday|वेडनेसडे|वेन्सडे|वेंसडे|वेनसडे|वेडनसडे","thursday|थर्सडे","instagram|इंस्टाग्राम","youtube|यूट्यूब|tube","होली|holi","referral|रेफरल","landing|लैंडिंग","budget|बजट","intern|इंटर्न","investors|इन्वेस्टर्स","deck|डेक","vendor|vender|वेंडर","contract|कॉन्ट्रैक्ट"]
NAMES = ["priya","rahul","neha","vikram"]
tok = lambda s: re.findall(r"[\w\u0900-\u097f]+", s.lower())
def wer(r, h):
    d = list(range(len(h)+1))
    for i, x in enumerate(r, 1):
        p, d[0] = d[0], i
        for j, y in enumerate(h, 1): p, d[j] = d[j], min(d[j]+1, d[j-1]+1, p+(x != y))
    return d[-1]
res = {}
for m in sys.argv[1:]:
    w = Whistle(str(here.parent / "models" / f"{m}.cact"))
    for cond in [f"{v}/{c}" for v in ("lekha","aman","tara") for c in ("clean","far")]:
        for kw in (None,):
            hit = tot = err = n = 0; miss = []; secs = 0; t = time.time(); texts = []
            for k, r in enumerate(rows):
                f = str(here / "audio" / "{}_{:02d}_{}.wav".format(cond.split("/")[0], k, cond.split("/")[1]))
                with wave.open(f) as wf: secs += wf.getnframes() / wf.getframerate()
                h = w.transcribe(f, keywords=kw)["text"] if kw else w.transcribe(f)["text"]
                texts.append(h); R, H = tok(r[3]), tok(h); err += wer(R, H); n += len(R)
                for key in KEY:
                    alts = key.split("|")
                    if any(a in R for a in alts):
                        tot += 1
                        if any(a in H for a in alts): hit += 1
                        else: miss.append(f"{r[0]} {alts[0]}")
            name = f"{m}/{cond}{'+names' if kw else ''}"; res[name] = texts
            print(f"{name:24} key words {hit}/{tot} = {hit/tot:.0%} | WER {err/n:.0%} | {secs:.0f}s audio in {time.time()-t:.1f}s\n    missed: {', '.join(miss)}")
(here / f"out_asr_{sys.argv[1]}.json").write_text(json.dumps(res, ensure_ascii=False, indent=1))
