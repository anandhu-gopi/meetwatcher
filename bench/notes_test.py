"""Notes extraction test against a local llama-server. usage: notes_test.py <roman|asr> [port]"""
import json, sys, time, urllib.request, pathlib
here = pathlib.Path(__file__).parent
style, port = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else "8099")
rows = json.loads((here / "meeting.json").read_text())
col = 2 if style == "roman" else 3
transcript = "\n".join(f"[{r[0]}] {r[1]}: {r[col]}" for r in rows)

SYSTEM = """You extract notes from a meeting transcript. The speech is Hindi, English and Hinglish. Output JSON only.
- decision: something the group agreed to. A proposal is NOT a decision until someone agrees.
- dropped: an idea that was proposed and then rejected, abandoned or deferred ("chhodo", "let's not", "baad mein dekhte hain"). Never list it as a decision.
- action: a task someone will do. Set owner only if the transcript names or clearly implies the person ("main karunga" = the speaker). Otherwise owner is null.
- question: raised but not settled.
- due: copy the date phrase exactly as spoken, or null. Do not convert it.
- q: copied exactly from one transcript line, without the time or speaker name.
- ts: the mm:ss of that line.
- If a detail changes later in the meeting, output both items.
- Write text and points in English."""
nstr = {"type": ["string", "null"]}
SCHEMA = {"type": "object", "required": ["items", "points"], "properties": {
  "items": {"type": "array", "items": {"type": "object", "required": ["t","text","owner","due","q","ts"], "properties": {
    "t": {"enum": ["decision","action","dropped","question"]}, "text": {"type": "string"},
    "owner": nstr, "due": nstr, "q": {"type": "string"}, "ts": {"type": "string"}}}},
  "points": {"type": "array", "items": {"type": "string"}}}}
body = {"messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": transcript}],
        "temperature": 0, "max_tokens": 2500, "chat_template_kwargs": {"enable_thinking": False},
        "response_format": {"type": "json_schema", "json_schema": {"name": "notes", "schema": SCHEMA}}}
t = time.time()
req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
r = json.load(urllib.request.urlopen(req, timeout=300))
dt = time.time() - t
out = json.loads(r["choices"][0]["message"]["content"])
(here / f"out_notes_{style}.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))
lines = {row[0]: row[col] for row in rows}
for i in out["items"]:
    ok = i["q"].strip() in lines.get(i["ts"], "")
    where = "quote ok" if ok else ("WRONG TS" if any(i["q"].strip() in l for l in lines.values()) else "QUOTE NOT FOUND")
    print(f'{i["t"]:9}| {i["text"]} | owner={i["owner"]} | due={i["due"]} | {i["ts"]} | {where}')
print("points:", *out["points"], sep="\n  - ")
u, tm = r["usage"], r.get("timings", {})
print(f'\n{style}: {dt:.1f}s, prompt {u["prompt_tokens"]} tok, output {u["completion_tokens"]} tok, {tm.get("predicted_per_second",0):.0f} tok/s')
