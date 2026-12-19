"""Single-call notes extraction (schema from docs/BACKEND.md section 5) against a local llama-server.
usage: notes_run.py <model label> <prompt v1|v2> <port> [roman asr noisy ...]"""
import json, sys, time, urllib.request, pathlib
here = pathlib.Path(__file__).parent
label, pv, port = sys.argv[1:4]
styles = sys.argv[4:] or ["roman", "asr", "noisy"]
rows = json.loads((here.parent / "meeting.json").read_text())
noisy = json.loads((here.parent / "out_asr_akshar-v4.json").read_text())["akshar-v4/lekha/clean"]
(here / "out").mkdir(exist_ok=True)
nstr = {"type": ["string", "null"]}
SCHEMA = {"type": "object", "required": ["items"], "properties": {"items": {"type": "array", "items": {
    "type": "object", "required": ["t", "about", "text", "owner", "due", "q", "ts"], "properties": {
    "t": {"enum": ["decision", "action", "dropped", "question", "point"]}, "about": {"type": "string"}, "text": {"type": "string"},
    "owner": nstr, "due": nstr, "q": {"type": "string"}, "ts": {"type": "string"}}}}}}

if pv != "v1":   # evidence first: the model writes ts and quote before it makes a claim (same fields as BACKEND.md)
    it = SCHEMA["properties"]["items"]["items"]; P = it["properties"]
    P["q"] = {"type": "string", "minLength": 1}; P["ts"] = {"type": "string", "pattern": "^[0-9]{2}:[0-9]{2}$"}
    it["required"] = ["ts", "q", "t", "about", "text", "owner", "due"]; it["properties"] = {k: P[k] for k in it["required"]}

for style in styles:
    text = {r[0]: (r[2] if style == "roman" else r[3] if style == "asr" else noisy[k]) for k, r in enumerate(rows)}
    transcript = "\n".join(f"[{r[0]}] {r[1]}: {text[r[0]]}" for r in rows)
    body = {"messages": [{"role": "system", "content": (here / f"prompt_{pv}.txt").read_text().strip()}, {"role": "user", "content": transcript}],
            "temperature": 0, "max_tokens": 3000, "cache_prompt": False, "chat_template_kwargs": {"enable_thinking": False},
            "response_format": {"type": "json_schema", "json_schema": {"name": "notes", "schema": SCHEMA}}}
    t = time.time()
    req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
    r = json.load(urllib.request.urlopen(req, timeout=600))
    c, tm = r["choices"][0], r.get("timings", {})
    st = {"secs": round(time.time() - t, 1), "prompt_tok": r["usage"]["prompt_tokens"], "out_tok": r["usage"]["completion_tokens"],
          "prompt_tps": round(tm.get("prompt_per_second", 0)), "out_tps": round(tm.get("predicted_per_second", 0), 1),
          "finish": c["finish_reason"], "reasoning_chars": len(c["message"].get("reasoning_content") or "")}
    raw = c["message"]["content"]
    print(f"\n##### {label} {pv} {style}: {st}")
    try: items = json.loads(raw)["items"]
    except (json.JSONDecodeError, KeyError) as e:
        print("BAD JSON:", e, "| tail:", raw[-400:]); items = None
    for i in items or []:
        q = i["q"].strip()
        i["_quote"] = ("EMPTY" if not q else "ok" if q in text.get(i["ts"], "") else "WRONG TS" if any(q in l for l in text.values()) else "NOT FOUND")
        print(f'{i["t"]:8} | {i["about"]} | {i["text"]} | own={i["owner"]} | due={i["due"]} | {i["ts"]} | {i["_quote"]}' + ("" if i["_quote"] == "ok" else f' | q={q}'))
    (here / "out" / f"{label}_{pv}_{style}.json").write_text(json.dumps({"stats": st, "items": items, "raw": raw if items is None else None}, ensure_ascii=False, indent=1))
