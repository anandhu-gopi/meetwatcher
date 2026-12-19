"""Transcribe the synthetic clips with Qwen3-ASR; score with score_asr.py. usage: qwen_test.py <voice> [names|dnames] [hindi] [clean|far] (one process per voice)"""
import sys, json, time, wave, pathlib, resource
import numpy as np, sherpa_onnx
here = pathlib.Path(__file__).parent; voice = sys.argv[1]; names = "names" in sys.argv[2:]; dn = "dnames" in sys.argv[2:]
d = next((here.parent / "models" / "qwen3-asr").glob("sherpa-onnx-*/"))
t = time.time()
rec = sherpa_onnx.OfflineRecognizer.from_qwen3_asr(conv_frontend=str(d/"conv_frontend.onnx"), encoder=str(d/"encoder.int8.onnx"),
    decoder=str(d/"decoder.int8.onnx"), tokenizer=str(d/"tokenizer"), num_threads=2, hotwords="Priya,Rahul,Neha,Vikram" if names else "प्रिया,राहुल,नेहा,विक्रम" if dn else "")
load = time.time() - t; n = len(json.loads((here / "meeting.json").read_text())); res = {}; hindi = "hindi" in sys.argv[2:]; tag = ("+hindi" if hindi else "") + ("+names" if names else "+dnames" if dn else "")
conds = [c for c in ("clean", "far") if c in sys.argv[2:]] or ["clean", "far"]
for cond in conds:
    secs = 0; out = []; t = time.time()
    for k in range(n):
        with wave.open(str(here / "audio" / f"{voice}_{k:02d}_{cond}.wav")) as w:
            x = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
        secs += len(x) / 16000; s = rec.create_stream(); hindi and s.set_option("language", "Hindi"); s.accept_waveform(16000, x); rec.decode_stream(s); out.append(s.result.text)
    res[f"qwen{tag}/{voice}/{cond}"] = out
    print(f"qwen{tag}/{voice}/{cond}: {secs:.0f}s audio in {time.time()-t:.1f}s, load {load:.1f}s, peak {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1e9:.2f} GB")
(here / f"out_asr_qwen{tag}_{voice}{"_" + conds[0] if len(conds) == 1 else ""}.json").write_text(json.dumps(res, ensure_ascii=False, indent=1))
