"""One line in, one short English title out: no context, no keep/reject. usage: run1.py <label> <port> <style>   styles: chat (examples as earlier turns), translate (for translator models)"""
import json, pathlib, sys, time, urllib.request
H = pathlib.Path(__file__).parent; label, port, style = sys.argv[1:4]; C = [c for c in json.load(open(H / "cases.json")) if c["from"] == "finder"]; out = []
SYS = "Translate one line from a Hindi-English meeting into a short English note, at most 10 words. The word before the line says what kind of note it is. Keep every name, number and day. Never guess a word you do not understand: leave it as it is. Add nothing."
KIND = {"action": "Task", "decision": "Decision", "dropped": "Dropped idea", "question": "Open question"}
EX = [("Task", "मैं सोमवार तक प्लंबर को बुला लूंगा", "Call the plumber by Monday"), ("Decision", "ओके पेंटिंग का बजट 30,000 फाइनल", "Painting budget is 30,000"), ("Dropped idea", "नए परदे", "New curtains"),
      ("Open question", "सोफा बेच दें क्या", "Should we sell the sofa?"), ("Task", "चाबी की copy भी बनवानी है कोई करवा लेना", "Get a copy of the key made"), ("Decision", "5 April को तो छुट्टी है party 12 April को रखते हैं", "Party moved to 12 April, because 5 April is a holiday"),
      ("Task", "फर्श की सफाई मीना तुम कर लोगी कल तक", "Meena to clean the floor by tomorrow"), ("Task", "सफाई मैं कर लेता हूं रविवार तक", "Do the cleaning by Sunday")]
for c in C:
    if style == "chat": m = [{"role": "system", "content": SYS}] + [x for k, a, b in EX for x in ({"role": "user", "content": f"{k}: {a}"}, {"role": "assistant", "content": b})] + [{"role": "user", "content": f"{KIND[c['kind']]}: {c['clean']}"}]
    else: m = [{"role": "user", "content": "Translate to English:\n" + c["clean"]}]
    b = {"messages": m, "temperature": 0, "max_tokens": 40, "stop": ["\n", "</think>"], "cache_prompt": True, "chat_template_kwargs": {"enable_thinking": False}}
    t = time.time(); r = json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(b).encode(), {"Content-Type": "application/json"}), timeout=120))
    out.append({**c, "title": r["choices"][0]["message"]["content"].strip(), "in": r["usage"]["prompt_tokens"], "new": r.get("timings", {}).get("prompt_n", 0), "out": r["usage"]["completion_tokens"], "s": time.time() - t}); o = out[-1]
    print(c["meeting"].replace("practice-", ""), "|", o["title"], "|", c["clean"][:100])
json.dump(out, open(H / f"out1_{label}_{style}.json", "w"), ensure_ascii=False, indent=1)
print(f"\n{label} {style}: tokens in {sum(o['in'] for o in out) // len(out)} (new {sum(o['new'] for o in out) // len(out)}), out {sum(o['out'] for o in out) / len(out):.0f}, {sum(o['s'] for o in out) / len(out):.2f} s a note")
