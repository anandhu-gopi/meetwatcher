"""Synthetic clips from meeting.json, in parallel.
Voices: lekha = Hindi voice, English words respelled in Devanagari so they are pronounced properly;
        aman/tara = Indian-English voices reading the Roman text.
Each gets clean, and far = -30 dB + pink noise, then gain-normalised."""
import json, subprocess, pathlib, re
from concurrent.futures import ThreadPoolExecutor
here = pathlib.Path(__file__).parent; a = here / "audio"; a.mkdir(exist_ok=True)
PH = {"march":"मार्च","friday":"फ्राइडे","wednesday":"वेन्ज़डे","thursday":"थर्सडे","landing":"लैंडिंग","page":"पेज","youtube":"यूट्यूब","instagram":"इंस्टाग्राम",
 "vendor":"वेंडर","vendors":"वेंडर्स","deck":"डेक","app":"ऐप","testing":"टेस्टिंग","launch":"लॉन्च","done":"डन","idea":"आइडिया","enough":"इनफ","budget":"बजट",
 "referral":"रेफरल","program":"प्रोग्राम","beta":"बीटा","users":"यूज़र्स","target":"टारगेट","ads":"ऐड्स","intern":"इंटर्न","hire":"हायर","contract":"कॉन्ट्रैक्ट","okay":"ओके"}
ff = ["ffmpeg", "-y", "-loglevel", "error"]; enc = ["-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le"]
rows = json.loads((here / "meeting.json").read_text())
def job(x):
    v, n = x; r = rows[n]
    text = r[2] if v != "lekha" else " ".join(PH.get(w, w) for w in r[3].split())
    raw, far = a / f"{v}_{n:02d}.aiff", a / f"{v}_{n:02d}_tmp.wav"
    subprocess.run(["say", "-v", v.capitalize(), "-r", "170", "-o", str(raw), text], check=True)
    subprocess.run(ff + ["-i", str(raw), *enc, str(a / f"{v}_{n:02d}_clean.wav")], check=True)
    subprocess.run(ff + ["-i", str(raw), "-f", "lavfi", "-i", "anoisesrc=color=pink:amplitude=0.006:seed=7", "-filter_complex",
        "[0]volume=-30dB,aresample=16000[s];[1]aresample=16000[n];[s][n]amix=inputs=2:duration=first:normalize=0", *enc, str(far)], check=True)
    subprocess.run(ff + ["-i", str(far), "-af", "loudnorm=I=-20:TP=-2", *enc, str(a / f"{v}_{n:02d}_far.wav")], check=True)
    raw.unlink(); far.unlink()
with ThreadPoolExecutor(5) as p: list(p.map(job, [(v, n) for v in ("lekha", "aman", "tara") for n in range(len(rows))]))
