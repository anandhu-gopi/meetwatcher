"""Cut the test set out of raw/hindi.parquet. Same input always gives the same clips. usage: build.py"""
import collections, io, json, pathlib, re
import pyarrow.parquet as pq, soundfile as sf
from score import slots
here = pathlib.Path(__file__).parent; SR = 16000
COND = {"Near field": "near", "Far field": "far", "In the wild": "wild"}
# 4-minute pieces for "who said what": 3+ people who all really talk, mostly one at a time like a meeting. (sample, start second)
SESSIONS = [("hindi_053", 320), ("hindi_054", 20), ("hindi_077", 380), ("hindi_080", 220), ("hindi_075", 0), ("hindi_033", 60), ("hindi_047", 180), ("hindi_039", 300)]
LEN, PER_COND, PER_REC = 240, 600, 80   # seconds
BAD = re.compile(r"intelligible|unitelligible|inaudible|remove|[{}]", re.I)

def islands(T):
    """Stretches of talk with silence (or a clean hand-over) on both sides, so no word is cut in half."""
    out = []
    for t in sorted(T, key=lambda t: t["start_time"]):
        if out and t["start_time"] < out[-1][1] - 0.05: out[-1][1] = max(out[-1][1], t["end_time"]); out[-1][2].append(t)
        else: out.append([t["start_time"], t["end_time"], [t]])
    return out

def clips(row):
    cur = None
    for a, b, T in islands(row["annotated_transcript"]):
        ok = not any(BAD.search(t["transcript"]) for t in T)
        if cur and ok and a - cur[1] < 1.5 and b - cur[0] <= 20: cur = [cur[0], b, cur[2] + T]; continue
        if cur: yield cur
        cur = [a, b, T] if ok and b - a <= 20 else None
    if cur: yield cur

f = pq.ParquetFile(here / "raw/hindi.parquet"); meta = f.read(columns=[c for c in f.schema_arrow.names if c != "audio"]).to_pylist()
by = collections.defaultdict(list)
for r in meta:
    c = COND[r["dataset_type"]]
    for a, b, T in clips(r):
        talk = sum(t["end_time"] - t["start_time"] for t in T); S = slots(" ".join(t["transcript"] for t in T)); n = len(S)
        if not 6 <= b - a <= 20 or b > r["duration_seconds"] + 0.05 or n < 10 or not 1 <= n / (b - a) <= 5.5 or talk > 1.05 * (b - a): continue
        eng = sum(s["en"] for s in S) / n; num = sum(s["num"] for s in S)
        by[c].append((min(eng, 0.4) + 0.1 * min(num, 2), r, a, b, T))
speech = []
for c, L in by.items():
    used = collections.Counter(); tot = 0
    for s, r, a, b, T in sorted(L, key=lambda x: (-x[0], x[1]["sample_id"], x[2])):   # mixed Hindi-English and numbers first, never many clips from one recording
        if tot >= PER_COND: break
        if used[r["recording_id"]] + b - a > PER_REC: continue
        used[r["recording_id"]] += b - a; tot += b - a
        speech.append({"id": f"{c}_{r['sample_id'][6:]}_{int(a):04d}", "room": c, "sample": r["sample_id"], "from": a, "to": b, "text": " ".join(t["transcript"].strip() for t in T)})
sessions = []
for sid, a in SESSIONS:
    r = next(r for r in meta if r["sample_id"] == sid); b = min(a + LEN, r["duration_seconds"]); turns = []
    for t in sorted(r["annotated_transcript"], key=lambda t: t["start_time"]):
        if t["end_time"] > a and t["start_time"] < b: turns.append({"start": round(max(t["start_time"], a) - a, 2), "end": round(min(t["end_time"], b) - a, 2), "speaker": t["speaker_id"], "text": t["transcript"], **({"cut": True} if t["start_time"] < a or t["end_time"] > b else {})})
    sessions.append({"id": f"{COND[r['dataset_type']]}_{sid[6:]}", "room": COND[r["dataset_type"]], "sample": sid, "from": a, "to": b, "people": len({t["speaker"] for t in turns}), "turns": turns})
want = collections.defaultdict(list)
for x in speech: want[x["sample"]].append(("speech", x))
for x in sessions: want[x["sample"]].append(("sessions", x))
for d in ("speech", "sessions"): (here / "audio" / d).mkdir(parents=True, exist_ok=True); [p.unlink() for p in (here / "audio" / d).glob("*.wav")]
i = 0
for g in range(f.metadata.num_row_groups):
    ids = [r["sample_id"] for r in meta[i:i + f.metadata.row_group(g).num_rows]]; i += len(ids)
    if not any(s in want for s in ids): continue
    col = f.read_row_group(g, columns=["audio"]).column("audio")
    for k, s in enumerate(ids):
        if s not in want: continue
        x, sr = sf.read(io.BytesIO(col[k].as_py()["bytes"]), dtype="float32"); assert sr == SR and x.ndim == 1, (s, sr, x.shape)
        for d, e in want[s]:
            p = 0.1 if d == "speech" else 0   # a little air around each clip
            sf.write(here / "audio" / d / f"{e['id']}.wav", x[int(max(0, e["from"] - p) * SR):int((e["to"] + p) * SR)], SR, subtype="PCM_16")
json.dump({"speech": speech, "sessions": sessions}, open(here / "truth.json", "w"), ensure_ascii=False, indent=1)
for c in by: L = [x for x in speech if x["room"] == c]; print(c, len(L), "clips", round(sum(x["to"] - x["from"] for x in L) / 60, 1), "min from", len({x["sample"] for x in L}), "samples")
for s in sessions: print(s["id"], s["people"], "people", len(s["turns"]), "turns", round((s["to"] - s["from"]) / 60, 1), "min")
