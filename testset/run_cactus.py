"""Transcribe the test set with AksharSTT or Shruti. usage: run_cactus.py <akshar-v4|shruti>"""
import os; os.environ.update(CACTUS_TELEMETRY="0", DO_NOT_TRACK="1")
import json, pathlib, sys, time
from cactus import Whistle
here = pathlib.Path(__file__).parent; m = sys.argv[1]; T = json.load(open(here / "truth.json"))["speech"]; (here / "out").mkdir(exist_ok=True)
w = Whistle(str(here.parent / "models" / f"{m}.cact")); t = time.time()
out = {x["id"]: w.transcribe(str(here / "audio/speech" / f"{x['id']}.wav"))["text"] for x in T}; s = time.time() - t
json.dump(out, open(here / f"out/speech_{m}.json", "w"), ensure_ascii=False, indent=1); d = sum(x["to"] - x["from"] for x in T); print(m, f"{s:.1f}s for {d / 60:.1f} min of audio = {d / s:.0f}x real time")
