"""Does keyword biasing fix names? Hindi-voice clean clips only. usage: kw_test.py <model>"""
import os; os.environ.update(CACTUS_TELEMETRY="0", DO_NOT_TRACK="1")
import json, sys, pathlib
from cactus import Whistle
here = pathlib.Path(__file__).parent; rows = json.loads((here/"meeting.json").read_text())
w = Whistle(str(here.parent/"models"/f"{sys.argv[1]}.cact"))
KW = {"none": None, "latin": ["priya","rahul","neha","vikram","friday","wednesday","thursday","landing page","youtube"],
      "devanagari": ["प्रिया","राहुल","नेहा","विक्रम"], "both": ["प्रिया","राहुल","नेहा","विक्रम","friday","wednesday","thursday","landing page","youtube"]}
for k in (0,2,7,9,12,21,25,28,29):
    print(rows[k][0], "REF", rows[k][3]); f = str(here/"audio"/f"lekha_{k:02d}_clean.wav"); seen = {}
    for n, kw in KW.items(): seen.setdefault(w.transcribe(f, keywords=kw)["text"], []).append(n)
    for t, ns in seen.items(): print("     ", sys.argv[1], "/".join(ns), "→", t)
