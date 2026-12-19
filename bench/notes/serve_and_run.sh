#!/bin/zsh
# usage: serve_and_run.sh <gguf> <label> <port> <prompt version> [styles...]
H=${0:A:h}; G=$1; L=$2; P=$3; V=$4; shift 4
mkdir -p $H/logs
/usr/bin/time -l llama-server -m $G --host 127.0.0.1 --port $P -c 8192 -np 1 -ngl 99 -cram 0 --no-webui > $H/logs/${L}_${V}_server.log 2>&1 &
W=$!
for i in {1..180}; do curl -sf http://127.0.0.1:$P/health >/dev/null && break; kill -0 $W 2>/dev/null || { echo "SERVER DIED"; tail -30 $H/logs/${L}_${V}_server.log; exit 1; }; sleep 1; done
S=$(pgrep -P $W llama-server)
python3 -I $H/notes_run.py $L $V $P "$@" 2>&1 | tee $H/logs/${L}_${V}_run.txt
echo "--- memory (server pid $S)" | tee -a $H/logs/${L}_${V}_run.txt
vmmap --summary $S 2>/dev/null | grep -i "physical footprint" | tee -a $H/logs/${L}_${V}_run.txt
kill -INT $S; wait $W
grep -E "maximum resident|peak memory footprint" $H/logs/${L}_${V}_server.log | tee -a $H/logs/${L}_${V}_run.txt
