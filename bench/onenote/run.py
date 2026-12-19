"""Ask a small model about one note at a time. usage: run.py <label> <port> [prompt file]"""
import json, pathlib, re, sys, time, urllib.request
H = pathlib.Path(__file__).parent; label, port = sys.argv[1:3]; P = (H / (sys.argv[3] if len(sys.argv) > 3 else "prompt1.txt")).read_text().strip()
C = json.load(open(H / "cases.json")); schema = {"type": "object", "required": ["keep", "title"], "properties": {"keep": {"type": "boolean"}, "title": {"type": "string", "maxLength": 70}}}
KIND = {"action": "task", "decision": "decision", "dropped": "dropped idea", "question": "open question"}; out = []; T = time.time()
for c in C:
    u = f"Kind: {KIND[c['kind']]}\n" + "\n".join(("> " if i == c["at"] else "  ") + f"{l['speaker']}: {c['q'] if i == c['at'] else l['text'][:200]}" for i, l in enumerate(c["lines"]))
    b = {"messages": [{"role": "system", "content": P}, {"role": "user", "content": u}], "temperature": 0, "max_tokens": 60, "chat_template_kwargs": {"enable_thinking": False},
         "response_format": {"type": "json_schema", "json_schema": {"name": "n", "schema": schema}}}
    t = time.time(); r = json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(b).encode(), {"Content-Type": "application/json"}), timeout=120))
    try: a = json.loads(r["choices"][0]["message"]["content"])
    except ValueError: a = {"keep": None, "title": "BAD JSON " + r["choices"][0]["message"]["content"]}
    out.append({**c, **a, "in": r["usage"]["prompt_tokens"], "out": r["usage"]["completion_tokens"], "s": time.time() - t})
name = label + ("" if len(sys.argv) < 4 else "_" + pathlib.Path(sys.argv[3]).stem); json.dump(out, open(H / f"out_{name}.json", "w"), ensure_ascii=False, indent=1)
real = [o for o in out if o["real"]]; ff = [o for o in out if not o["real"] and o["from"] == "finder"]; rt = [o for o in out if o["from"] == "random talk"]
for o in real + ff: print("KEEP" if o["keep"] else "drop", "|", o["meeting"][9:] if o["real"] else "FALSE " + o["meeting"], "|", o["kind"], "|", o["title"], "|", o["q"][:90])
print(f"\n{name}: real notes kept {sum(bool(o['keep']) for o in real)}/{len(real)} | finder's false notes rejected {sum(not o['keep'] for o in ff)}/{len(ff)} | everyday talk rejected {sum(not o['keep'] for o in rt)}/{len(rt)} | tokens in {sum(o['in'] for o in out) // len(out)}, out {sum(o['out'] for o in out) / len(out):.0f} | {sum(o['s'] for o in out) / len(out):.2f} s a note on this Mac")
