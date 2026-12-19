#!/bin/bash
# usage: serve.sh <gguf> <label> <port> <prompt files...>   runs the one-note test with the phone's settings (2048-token context) and prints peak memory
H="$(cd "$(dirname "$0")" && pwd)"; G=$1; L=$2; P=$3; shift 3
/usr/bin/time -l llama-server -m "$G" --host 127.0.0.1 --port $P -c 2048 -np 1 -ngl 99 -cram 0 --no-webui > "$H/$L.log" 2>&1 & W=$!
for i in $(seq 60); do curl -sf http://127.0.0.1:$P/health >/dev/null && break; kill -0 $W 2>/dev/null || { echo "SERVER DIED"; tail -20 "$H/$L.log"; exit 1; }; sleep 0.5; done
for p in "$@"; do python3 -I "$H/run.py" $L $P $p; done
kill -INT $(pgrep -P $W llama-server); wait $W 2>/dev/null; awk '/maximum resident/{printf "peak resident %.2f GB, ",$1/1e9} /peak memory footprint/{printf "peak footprint %.2f GB\n",$1/1e9}' "$H/$L.log"
