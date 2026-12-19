"""AksharSTT/Shruti on all lines with a realistic hint list: typed names (Devanagari) + every weekday and month. No words from the meeting itself.
usage: hints_test.py <model>"""
import os; os.environ.update(CACTUS_TELEMETRY="0", DO_NOT_TRACK="1")
import json, sys, time, pathlib
from cactus import Whistle
here = pathlib.Path(__file__).parent; rows = json.loads((here/"meeting.json").read_text()); m = sys.argv[1]
w = Whistle(str(here.parent/"models"/f"{m}.cact"))
NAMES = ["प्रिया","राहुल","नेहा","विक्रम"]
DAYS = "monday tuesday wednesday thursday friday saturday sunday january february march april may june july august september october november december".split()
res = {}
for tag, kw in (("+namesdeva", NAMES), ("+names+weekdays", NAMES + DAYS[:7]), ("+names+days", NAMES + DAYS)):
    for c in ("clean", "far"):
        t = time.time(); res[f"{m}{tag}/lekha/{c}"] = [w.transcribe(str(here/"audio"/f"lekha_{k:02d}_{c}.wav"), keywords=kw)["text"] for k in range(len(rows))]
        print(m, tag, c, f"{time.time()-t:.1f}s")
(here/f"out_asr_hints_{m}.json").write_text(json.dumps(res, ensure_ascii=False, indent=1))
