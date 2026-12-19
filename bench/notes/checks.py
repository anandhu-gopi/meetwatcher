"""Applies the plain-code checks of docs/BACKEND.md section 6 to saved items, then builds TODO / Summary / Timeline.
Shows which model mistakes code alone can repair. usage: checks.py <out/file.json> <roman|asr|noisy>"""
import json, sys, re, unicodedata, pathlib
from difflib import SequenceMatcher
here = pathlib.Path(__file__).parent
rows = json.loads((here.parent / "meeting.json").read_text())
noisy = json.loads((here.parent / "out_asr_akshar-v4.json").read_text())["akshar-v4/lekha/clean"]
style = sys.argv[2]
L = [(r[0], r[1], r[2] if style == "roman" else r[3] if style == "asr" else noisy[k]) for k, r in enumerate(rows)]
NAMES = {r[1]: None for r in rows}                       # in the app: the names typed by the user
NAME_FORMS = {"Priya": ["priya", "प्रिया"], "Rahul": ["rahul", "राहुल"], "Neha": ["neha", "नेहा"]}
DAYS = {"MON": "monday|somvaar|सोमवार", "TUE": "tuesday|mangalvaar|मंगलवार", "WED": "wednesday|budhvaar|बुधवार", "THU": "thursday|guruvaar|गुरुवार",
        "FRI": "friday|shukravaar|शुक्रवार", "SAT": "saturday|shanivaar|शनिवार", "SUN": "sunday|ravivaar|रविवार", "MAR": "march|मार्च", "APR": "april|अप्रैल", "KAL": "kal|कल|tomorrow"}
NUM = {"एक": 1, "दो": 2, "do": 2, "तीन": 3, "चार": 4, "पांच": 5, "दस": 10, "पंद्रह": 15, "बाईस": 22, "पचास": 50, "pachaas": 50, "pachas": 50}
SCALE = {"सौ": 100, "sau": 100, "hundred": 100, "हजार": 1000, "hazaar": 1000, "thousand": 1000, "k": 1000, "लाख": 100000, "lakh": 100000, "lakhs": 100000}
def norm(s):
    s = unicodedata.normalize("NFD", (s or "").lower()).replace("\u093c", "").replace("\u0901", "\u0902")
    return re.sub(r"(?<=\d),(?=\d)", "", s)
toks = lambda s: re.findall(r"\d+\.\d+|\d+|[^\W\d_][\w\u0900-\u097f]*", norm(s))
def facts(s):
    T, f, i = toks(s), set(), 0
    for k, v in DAYS.items():
        if any(w in T for w in v.split("|")): f.add(k)
    for n, v in NAME_FORMS.items():
        if any(norm(w) in T for w in v): f.add(n)
    while i < len(T):
        total = cur = 0; used = False
        while i < len(T):
            w = T[i]; nxt = T[i+1] if i+1 < len(T) else ""
            if re.fullmatch(r"[\d.]+", w): cur = float(w)
            elif w in NUM and (w not in ("do", "एक", "दो") or nxt in SCALE): cur = NUM[w]
            elif w in SCALE and (used or w in ("सौ", "sau")): total += (cur or 1) * SCALE[w]; cur = 0
            else: break
            used = True; i += 1
        if used: f.add(str(int(total + cur)))
        else: i += 1
    return f
sec = lambda ts: int(ts[:2]) * 60 + int(ts[3:5]) if re.fullmatch(r"\d\d:\d\d", ts or "") else -999
def sim(q, l):
    q, l = " ".join(toks(q)), " ".join(toks(l))
    return 1.0 if q and q in l else SequenceMatcher(None, q, l).ratio()
E_ = r"(?=\s|$|[.,?!])"   # not \b: Python does not count Devanagari vowel signs as word characters
FIRST = rf"(ूंगा|ूंगी|ता हूं|ती हूं){E_}|(unga|ungi|(leta|leti|karta|karti) hoon){E_}|\bi'll\b|\bi will\b"
res = json.loads(pathlib.Path(sys.argv[1]).read_text()); kept = []
for it in res["items"]:
    best = max(range(len(L)), key=lambda k: (round(sim(it["q"], L[k][2]), 2), -abs(sec(L[k][0]) - sec(it["ts"]))))
    s = sim(it["q"], L[best][2]); log = []
    if s < .85 or not it["q"].strip(): print(f'DROP no evidence ({s:.2f}): {it["t"]} {it["text"]}'); continue
    if L[best][0] != it["ts"]: log.append(f'ts {it["ts"]}->{L[best][0]}'); it["ts"] = L[best][0]
    near = L[max(0, best-2):best+3]; have = set().union(*[facts(l[2]) | {l[1]} for l in near])
    said = set().union(*[facts(l[2]) for l in near])
    miss = (facts(it["text"]) | facts(it["due"])) - have
    if miss: log.append(f"CHECK missing {sorted(miss)}")
    if it["due"] and facts(it["due"]) - {f for l in near for f in facts(l[2])}: log.append(f'due "{it["due"]}" was not said -> none'); it["due"] = None
    elif it["due"] and not facts(it["due"]): log.append(f'CHECK due "{it["due"]}" not readable as a date')
    if it["owner"]:
        o = next((n for n in NAMES if n.lower() in it["owner"].lower()), None)
        me = any(l[1] == o and re.search(FIRST, norm(l[2])) for l in [L[best]])
        if o and (o in said or me): it["owner"] = o
        else: log.append(f'owner {it["owner"]}->Open'); it["owner"] = None
    old = next((k for k in kept if k["about"].strip().lower() == it["about"].strip().lower() and (k["t"] == it["t"] or it["t"] == "dropped")), None)
    if old and sec(old["ts"]) <= sec(it["ts"]): kept.remove(old); log.append(f'replaces "{old["text"]}"')
    kept.append(it)
    if log: print(f'  {it["t"]} {it["about"]}: ' + "; ".join(log))
pr = lambda h, x: print(f"{h}\n" + "\n".join(x or ["  (none)"]))
pr("TODO", [f'  [{i["owner"] or "Open"}] {i["text"]} (due {i["due"] or "-"}) {i["ts"]}' for i in kept if i["t"] == "action"])
pr("SUMMARY", [f'  * {i["text"]}' for k in ("decision", "point") for i in kept if i["t"] == k] + [f'  * Considered but dropped: {i["about"]}' for i in kept if i["t"] == "dropped"] + [f'  * Still open: {i["text"]}' for i in kept if i["t"] == "question"])
pr("TIMELINE", [f'  {i["ts"]} {i["about"]} ({i["t"]})' for i in sorted(kept, key=lambda i: sec(i["ts"]))])
