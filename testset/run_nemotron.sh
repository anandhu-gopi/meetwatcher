#!/bin/bash
# Nemotron on the test set. usage: run_nemotron.sh hindi|base|diar
cd "$(dirname "$0")" || exit 1; R=$PWD/..; B=$R/models/nemo-speech/nemo-speech-0.3.1-macos-aarch64-metal/bin/nemo-speech; mkdir -p out/raw
if [ "$1" = diar ]; then
  O=out/raw/diar; rm -rf $O; mkdir -p $O; T=$(date +%s)
  for f in audio/sessions/*.wav; do /usr/bin/time -l "$B" diarize "$f" --model $R/models/nemotron/diar.q8_0.gguf --format json -o $O/$(basename "$f" .wav).json --force 2> $O/$(basename "$f" .wav).log || { echo "FAILED $f"; tail -3 $O/$(basename "$f" .wav).log; }; done
else
  O=out/raw/nemotron-$1; rm -rf $O; T=$(date +%s)
  /usr/bin/time -l "$B" transcribe audio/speech --model $R/models/nemotron/asr-$1.q8_0.gguf --language hi-IN --format json --output-dir $O > $O.stdout 2> $O.log || { echo FAILED; tail -5 $O.log; }
fi
echo "$1: $(( $(date +%s) - T ))s, peak $(cat $O.log $O/*.log 2>/dev/null | awk '/peak memory/{if($1>m)m=$1} END{printf "%.2f GB", m/1e9}')"
python3 -I - "$1" "$O" <<'PY'
import glob, json, pathlib, sys
n, d = sys.argv[1:]; R = {pathlib.Path(p).stem: json.load(open(p)) for p in glob.glob(d + "/*.json")}
if n == "diar": out = {k: [{"start": s["start"], "end": s["end"], "speaker": s["speaker"]} for s in v["segments"]] for k, v in R.items()}; f = "out/speakers_nemotron.json"
else: out = {k: v["text"] for k, v in R.items()}; f = f"out/speech_nemotron-{n}.json"
json.dump(out, open(f, "w"), ensure_ascii=False, indent=1); print(f, len(out))
PY
