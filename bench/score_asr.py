"""One scorer for every model: are the names, numbers and dates right? Spelling, script and digits-vs-words don't matter. usage: score_asr.py [-v]"""
import json, re, sys, glob, pathlib
here = pathlib.Path(__file__).parent; rows = json.loads((here / "meeting.json").read_text())
norm = lambda s: re.sub(r"(?<=\d),(?=\d)", "", s.lower().replace("\u093c", "").replace("ँ", "ं").replace("\u200d", ""))
K = {"Priya":"प्रिया|priya|पriya","Rahul":"राहुल|rahul","Neha":"नेहा|neha","Vikram":"विक्रम|vikram","15":"पंद्रह|पन्द्रह|पंद्रा|पंड्रा|15|fifteen|pandrah","22":"twenty.second|बाईस|बाइस|22|twenty-?\s?two|baees|bais",
 "2.5 lakh":r"दो लाख पचास हजार|250000|2\.5 ?(lakh|लाख)|2 ?(lakh|लाख) ?50|do lakh pachaas hazaar|do lakh pachas hazar","500":"पांच ?सौ|500|five hundred","100":r"सौ|100|\bsau\b",
 "March":"march|मार्च","Friday":"friday|थ्रा[ईइ] ?दे|फ्राइडे|फ्रायडे","shukravaar":"शुक्रवार|shukra?v?w?aa?r|friday","Wednesday":"wednesday|वेडनेसडे|वे[ने]?न?्?[सज]डे|वेंसडे|वेनसडे|वेडनसडे|वेन्जडे|वेन्सडे|वेंजडे",
 "Thursday":"thursday|थर्सडे|थर्स्डे","Instagram":"instagram|इंस्टाग्राम","YouTube":"youtube|you tube|यूट्यूब|यू ट्यूब","Holi":"होली|holi","referral":"referral|रेफरल|रेफेरल|रिफरल","landing":"landing|lending|लंडिंग|लैंडिंग|लेंडिंग",
 "budget":"budget|बजट","intern":"intern|इंटर्न","deck":r"\bdeck|डेक","vendor":"vendor|vender|वेंडर|वेन्डर","contract":"contract|कॉन्ट्रैक्ट|कांट्रैक्ट|कॉन्ट्रेक्ट"}
CRIT = ["Priya","Rahul","Neha","Vikram","15","22","2.5 lakh","500","100","March","Friday","shukravaar","Wednesday","Thursday"]
allr = {}
for f in sorted(glob.glob(str(here / "out_asr_*.json"))): allr.update(json.load(open(f)))
tot = {}
for name, texts in allr.items():
    miss = []; h = n = ch = cn = 0
    for r, t in zip(rows, texts):
        ref, hyp = norm(r[3]) + " | " + norm(r[2]), norm(t)
        for k, p in K.items():
            if k == "100" and re.search("500|पांच ?सौ", ref): continue
            if re.search(norm(p), ref) and not (k == "Friday" and "शुक्रवार" in ref) and not (k == "shukravaar" and "शुक्रवार" not in ref):
                ok = bool(re.search(norm(p), hyp)); n += 1; h += ok
                if k in CRIT: cn += 1; ch += ok
                if not ok: miss.append(f"{r[0]} {k}")
    m, v, c = name.split("/"); a = tot.setdefault((m, c), [0, 0, 0, 0]); a[0] += ch; a[1] += cn; a[2] += h; a[3] += n
    print(f"{name:24} names/numbers/dates {ch}/{cn} {ch/cn:4.0%} | all key words {h}/{n} {h/n:4.0%}" + (f"\n     missed: {', '.join(miss)}" if "-v" in sys.argv else ""))
print("\nAll voices:"); [print(f"  {m:12} {c:6} names/numbers/dates {a[0]}/{a[1]} {a[0]/a[1]:4.0%} | all key words {a[2]}/{a[3]} {a[2]/a[3]:4.0%}") for (m, c), a in sorted(tot.items(), key=lambda x: (x[0][1], x[0][0]))]
