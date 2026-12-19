"""One scorer for every model.
usage: score.py            scores everything in out/
  out/speech_<model>.json    {"<clip id>": "text", ...}
  out/speakers_<model>.json  {"<session id>": [{"start":s,"end":s,"speaker":x}, ...], ...}
English words count as right in either script (meeting / मीटिंग), numbers as digits or words, and common Hindi spelling variants are treated as the same word."""
import collections, functools, glob, itertools, json, pathlib, re, sys, unicodedata
here = pathlib.Path(__file__).parent
TAG = re.compile(r"[\[<][^\]>]*[\]>]"); FILL = set("अ आ अह आह उम अम हम्म हम हूं एह ओह hmm hm um uh ah oh".split()) - {"हम", "आ"}
ONES = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(); TENS = "x x twenty thirty forty fifty sixty seventy eighty ninety".split()
DATES = set("monday tuesday wednesday thursday friday saturday sunday january february march april june july august september october november december".split())
HDATES = "सोमवार मंगलवार बुधवार गुरुवार शुक्रवार शनिवार रविवार सोम मंगल कल परसों आज सुबह शाम हफ्ते महीने मंडे ट्यूसडे वेडनसडे थर्सडे फ्राइडे सैटरडे संडे जनवरी फरवरी मार्च अप्रैल मई जून जुलाई अगस्त सितंबर अक्टूबर नवंबर दिसंबर".split()

BIG = "सौ हजार लाख करोड़ थाउजेंड हंड्रेड मिलियन बिलियन क्रोर".split()
COUNT = BIG + """ज़ीरो शून्य एक दो तीन चार पांच पाँच छह छः छ सात आठ नौ दस ग्यारह बारह तेरह चौदह पंद्रह सोलह सत्रह अठारह उन्नीस बीस इक्कीस बाईस तेईस चौबीस पच्चीस छब्बीस सत्ताईस अट्ठाईस उनतीस तीस
इकतीस बत्तीस तैंतीस चौंतीस पैंतीस छत्तीस सैंतीस अड़तीस उनतालीस चालीस इकतालीस बयालीस तैंतालीस चवालीस पैंतालीस छियालीस सैंतालीस अड़तालीस उनचास पचास इक्यावन बावन तिरपन चौवन पचपन छप्पन सत्तावन अट्ठावन उनसठ साठ
इकसठ बासठ तिरसठ चौंसठ पैंसठ छियासठ सड़सठ अड़सठ उनहत्तर सत्तर इकहत्तर बहत्तर तिहत्तर चौहत्तर पचहत्तर छिहत्तर सतहत्तर अठहत्तर उन्यासी अस्सी इक्यासी बयासी तिरासी चौरासी पचासी छियासी सत्तासी अट्ठासी नवासी नब्बे
इक्यानवे बानवे तिरानवे चौरानवे पचानवे छियानवे सत्तानवे अट्ठानवे निन्यानवे सवा डेढ़ ढाई साढ़े वन टू थ्री फोर फाइव सिक्स सेवन सेवेन एट नाइन टेन इलेवन ट्वेल्व थर्टीन फोर्टीन फिफ्टीन सिक्सटीन सेवेंटीन एटीन नाइनटीन ट्वेंटी थर्टी फोर्टी फिफ्टी सिक्सटी सेवेंटी एटी नाइंटी नाइनटी""".split()

def say(n):
    if n < 20: return [ONES[n]]
    if n < 100: return [TENS[n // 10]] + ([ONES[n % 10]] if n % 10 else [])
    if n < 1000: return [ONES[n // 100], "hundred"] + (say(n % 100) if n % 100 else [])
    if n < 100000: return say(n // 1000) + ["thousand"] + (say(n % 1000) if n % 1000 else [])
    return [str(n)]

@functools.lru_cache(None)
def fold(w):
    w = unicodedata.normalize("NFD", w.lower()).replace("\u093c", ""); w = unicodedata.normalize("NFC", w)
    w = re.sub("[\u200b-\u200f\u0300-\u036f।॥ः]", "", w).replace("ँ", "ं"); w = re.sub("[ङञणनम]्(?=[क-ह])", "ं", w)
    w = {"यह": "ये", "वह": "वो", "व": "वो"}.get(w, w)
    w = w.translate(str.maketrans("ीूईऊॉऑॅऍ", "िुइउाआेए", "")); w = w.replace("य्ा", "्या")
    return re.sub("(?<=[^्])ये", "ए", re.sub("(?<=[^्])यि", "इ", w))

def toks(s):
    s = re.sub(r"(?<=\d),(?=\d)", "", s); s = re.sub(r"[₹$%]", " ", s)
    s = re.sub(r"(?<=\d)(?=[A-Za-z])|(?<=[A-Za-z])(?=\d)", " ", s)
    return [f for f in (fold(w) for w in re.findall(r"[\u0900-\u0963\u0970-\u097F\u200c\u200d]+|[A-Za-z']+|\d+(?:\.\d+)?", s.translate(str.maketrans("०१२३४५६७८९", "0123456789")))) if f and f not in SKIP and not re.fullmatch("[क-ह]|['’]+", f)]

def slots(text):
    """Reference text -> list of words, each with every spelling that counts as right."""
    out = []; text = TAG.sub(" ", text)
    for m in re.finditer(r"([^\s()]+)\s*\(([^()]*)\)|([^\s()]+)", text):
        if m[3]: out += [{"alts": [[w]] + ([["द"], ["दि"]] if w == "the" else []), "en": bool(re.match("[a-z]", w)), "num": w.isdigit(), "date": w in DATES or w in D} for w in toks(m[3])]; continue
        a, b = toks(m[1]), toks(m[2]); k = len(b) - len(a)
        while a and k > 0 and out and re.search("[a-z]", b[0]) and out[-1]["alts"][0][0][0] > "ऀ" and len(out[-1]["alts"]) == 1: a = out.pop()["alts"][0] + a; k -= 1   # "पिकल बॉल (Pickle ball)"
        while a and b and b[0].isdigit() and a[-1] in C and out and all(w in C for w in out[-1]["alts"][0]) and len(out[-1]["alts"]) == 1: a = out.pop()["alts"][0] + a   # "एटी थाउजेंड (80000)"
        k = len(m[2].strip()) - len(a)
        if re.fullmatch("[A-Z]{2,5}", m[2].strip()) and a and a[0] in ABC and k > 0 and len(out) >= k and all(len(s["alts"]) == 1 and s["alts"][0][0] in ABC for s in out[-k:]): a = [s["alts"][0][0] for s in out[-k:]] + a; del out[-k:]   # "जी डी पी (GDP)"
        if not a and not b: continue
        num = any(w[0].isdigit() for w in b) and b != ["1"]; alts = [x for x in (a, b) if x]
        if num and len(b) == 1 and b[0].isdigit(): alts.append(say(int(b[0])))
        if b and re.search("[a-z]", b[-1]) and len(b) > 1: alts.append(["".join(b)])
        if len(a) > 1 and not num: alts.append(["".join(a)])                                                     # "यू पी" = "यूपी"
        if re.fullmatch("[A-Z]{2,5}", m[2].strip()): alts.append(list(b[0]))                                       # "GDP" = "g d p"
        out.append({"alts": alts, "en": bool(b) and bool(re.match("[a-z]", b[0])), "num": num, "date": any(w in DATES for w in b) or any(w in D for w in a)})
    return out

def ed(a, b):
    p = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        q = [i]
        for j, y in enumerate(b, 1): q.append(min(p[j] + 1, q[-1] + 1, p[j - 1] + (x != y)))
        p = q
    return p[-1]

def align(S, H):
    """Cheapest way to line up the reference words with what the model wrote. Returns (errors, which words were right)."""
    INF = 1e9; n, m = len(S), len(H); C = [[INF] * (m + 1) for _ in range(n + 1)]; B = [[None] * (m + 1) for _ in range(n + 1)]; C[0][0] = 0
    for i in range(n + 1):
        for j in range(m + 1):
            c = C[i][j]
            if c >= INF: continue
            if j < m and c + 1 < C[i][j + 1]: C[i][j + 1] = c + 1; B[i][j + 1] = (i, j, 1)
            if i < n:
                L = len(S[i]["alts"][0])
                for k in range(0, min(m - j, max(map(len, S[i]["alts"])) + 1) + 1):
                    e = min(min(ed(a, H[j:j + k]), L if k == 0 else 99) for a in S[i]["alts"]); e = min(e, max(L, k))
                    if c + e < C[i + 1][j + k]: C[i + 1][j + k] = c + e; B[i + 1][j + k] = (i, j, e)
    ok = [False] * n; i, j = n, m
    while (i, j) != (0, 0):
        a, b, e = B[i][j]
        if a != i: ok[a] = e == 0
        i, j = a, b
    return C[n][m], ok

SKIP = {fold(w) for w in FILL}
ABC = {fold(w) for w in "ए बी सी डी ई एफ जी एच आई जे के एल एम एन ओ पी क्यू आर एस टी यू वी डब्ल्यू एक्स वाई जेड".split()}
D, C, SMALL = {fold(w) for w in HDATES}, {fold(w) for w in COUNT}, {fold(w) for w in "एक दो वन टू फोर एट टेन".split()}   # SMALL also means other words (a / give / for / at / then)

def speech(T, out):
    rows = collections.defaultdict(collections.Counter)
    for x in T:
        if x["id"] not in out: continue
        S, H = slots(x["text"]), toks(out[x["id"]]); e, ok = align(S, H); said = {w for s in S for a in s["alts"] for w in a}
        made_up = sum((w in DATES or w in D or w in C - SMALL or w[0].isdigit()) and w not in said for w in H)
        for r in (x["room"], "all"):
            c = rows[r]; c["clips"] += 1; c["words"] += sum(len(s["alts"][0]) for s in S); c["err"] += e; c["made_up"] += made_up
            for s, o in zip(S, ok):
                if s["en"]: c["en"] += 1; c["en_ok"] += o
                if s["num"] or s["date"]: c["key"] += 1; c["key_ok"] += o
    return rows

def speakers(x, hyp, step=0.01, collar=0.25):
    n = int((x["to"] - x["from"]) / step); ref = [set() for _ in range(n)]; hy = [set() for _ in range(n)]; skip = [False] * n
    for L, F in ((x["turns"], ref), (hyp, hy)):
        for t in L:
            for k in range(max(0, int(t["start"] / step)), min(n, int(t["end"] / step))): F[k].add(str(t["speaker"]))
    for t in x["turns"]:
        for b in (t["start"], t["end"]):
            for k in range(max(0, int((b - collar) / step)), min(n, int((b + collar) / step))): skip[k] = True
    J = collections.Counter((r, h) for R, H in zip(ref, hy) for r in R for h in H); rs = sorted({r for R in ref for r in R}); hs = [h for h, _ in collections.Counter(h for H in hy for h in H).most_common(8)]
    best = max(itertools.permutations(hs + [None] * len(rs), len(rs)), key=lambda p: sum(J[r, h] for r, h in zip(rs, p))) if len(hs) + len(rs) <= 9 else greedy(J, rs)
    M = {h: r for r, h in zip(rs, best) if h}; miss = fa = conf = tot = one = right = 0; per = collections.Counter(); pr = collections.Counter()
    for k in range(n):
        if skip[k]: continue
        R, H = ref[k], {M.get(h, "?" + h) for h in hy[k]}; tot += len(R); miss += max(0, len(R) - len(H)); fa += max(0, len(H) - len(R)); conf += min(len(R), len(H)) - len(R & H)
        if len(R) == 1: one += 1; r = next(iter(R)); per[r] += 1; right += r in H; pr[r] += r in H
    q = min((r for r in per if per[r] * step >= 3), key=lambda r: pr[r] / per[r], default=None)
    return {"der": (miss + fa + conf) / tot, "right": right, "one": one, "found": sum(v * step >= 2 for v in collections.Counter(h for H in hy for h in H).values()), "people": x["people"], "worst": pr[q] / per[q] if q else 0}

def greedy(J, rs):
    got = {}
    for (r, h), _ in J.most_common():
        if r not in got and h not in got.values(): got[r] = h
    return [got.get(r) for r in rs]

if __name__ == "__main__":
    truth = json.load(open(here / "truth.json")); pc = lambda a, b: f"{a / b:4.0%}" if b else "  - "
    print("SPEECH                        words wrong: near   far  wild   all | English words right | numbers+dates right | numbers+dates nobody said")
    for p in sorted(glob.glob(str(here / "out/speech_*.json"))):
        R = speech(truth["speech"], json.load(open(p))); a = R["all"]
        print(f"{pathlib.Path(p).stem[7:]:40}", *(pc(R[r]["err"], R[r]["words"]) + " " for r in ("near", "far", "wild", "all")), f"| {pc(a['en_ok'], a['en'])} of {a['en']} | {pc(a['key_ok'], a['key'])} of {a['key']} | {a['made_up']}" + ("" if a["clips"] == len(truth["speech"]) else f"  INCOMPLETE {a['clips']}/{len(truth['speech'])}"))
    print("\nSPEAKERS                      talk time given to the right person | worst-treated person | error rate (DER) | people found/real")
    for p in sorted(glob.glob(str(here / "out/speakers_*.json"))):
        o = json.load(open(p)); L = [(x, speakers(x, o[x["id"]])) for x in truth["sessions"] if x["id"] in o]
        if not L: continue
        print(f"{pathlib.Path(p).stem[9:]:28}  {pc(sum(r['right'] for _, r in L), sum(r['one'] for _, r in L))} | {sum(r['worst'] for _, r in L) / len(L):4.0%} | {sum(r['der'] for _, r in L) / len(L):4.0%} | " + "  ".join(f"{x['id']} {r['found']}/{r['people']}" for x, r in L))
