"""desk demo: a test page of buttons (big, medium, tiny) in random spots; desk finds and clicks each one and the page
says whether it was hit. Scores accuracy and speed, so changes to desk can be measured instead of guessed.

  desk demo [jev|ui|js] [N] jev (default): find each button from pixels with Jev, then click @
                            ui: find it by label in the accessibility tree instead, for comparison
                            js: read the page's DOM and click by element (desk js)
                            local: find it from pixels with a local Ollama vision model (no cloud; DESK_LOCAL_MODEL)
"""
import base64
import io
import json
import os
import random
import statistics
import subprocess
import time

from . import RUNTIME

# (id, text on the button, how a person would describe it, CSS size class)
TARGETS = [
    ("save", "Save", "the big green Save button", "big green"),
    ("delete", "Delete", "the big red Delete button", "big red"),
    ("send", "Send", "the big blue Send button", "big blue"),
    ("settings", "Settings", "the grey Settings button", "mid grey"),
    ("cancel", "Cancel", "the white Cancel button", "mid white"),
    ("upload", "Upload", "the purple Upload button", "mid purple"),
    ("next", "Next →", "the Next → button", "mid teal"),
    ("share", "Share", "the orange Share button", "mid orange"),
    ("close", "✕", "the small ✕ close button", "tiny dark"),
    ("gear", "⚙", "the small gear icon button", "tiny dark"),
    ("star", "☆", "the small star icon button", "tiny yellow"),
    ("help", "?", "the tiny ? help button", "tiny blue"),
]
PAGE = RUNTIME / "demo.html"
PAGE_TOP = 90  # screen points; Safari's tab and tool bars sit above this
CSS = """body{margin:0;background:#f4f1ea;font:16px -apple-system,sans-serif;height:100vh;overflow:hidden}
h1{position:fixed;left:24px;top:12px;margin:0;font-size:15px;color:#888;font-weight:500}
button{position:absolute;border:0;border-radius:10px;cursor:pointer;font-weight:600;color:#fff}
.big{padding:22px 44px;font-size:22px}.mid{padding:11px 20px;font-size:15px}
.tiny{width:26px;height:26px;padding:0;font-size:14px;border-radius:6px}
.green{background:#2e9d5b}.red{background:#d43c3c}.blue{background:#2f6fde}.grey{background:#7a7a7a}
.white{background:#fff;color:#333;border:1px solid #ccc}.purple{background:#7b4fd6}.teal{background:#15938a}
.orange{background:#e8822a}.dark{background:#333}.yellow{background:#e9b820;color:#333}"""


def page(targets, seed):
    """Buttons scattered over a 4x3 grid (one per cell, jittered), so none overlap. Each click sets the window
    title to 'hit <id> #<n>', which desk reads back through the accessibility tree; a click on nothing is a miss."""
    rng = random.Random(seed)
    cells = rng.sample([(c, r) for c in range(4) for r in range(3)], len(targets))
    buttons = "".join(
        f'<button id="{i}" class="{size}" aria-label="{text}" style="left:calc({c * 25 + 3 + rng.random() * 12}vw);'
        f'top:calc({r * 30 + 12 + rng.random() * 14}vh)">{text}</button>' for (i, text, _, size), (c, r) in zip(targets, cells))
    # a click also flashes the button, the way real buttons react, so desk's click sees the screen change at once
    js = ("let n=0,log=[];document.addEventListener('click',e=>{n++;const b=e.target.tagName==='BUTTON';log.push(b?e.target.id:'miss');"
          "document.title=(b?'hit '+e.target.id:'miss')+' #'+n+' · '+log.join(',');if(b){e.target.style.outline='5px solid #111';setTimeout(()=>e.target.style.outline='',400)}});")
    # a search box for typing tests: pressing return logs what's in it
    field = ('<input id="q" placeholder="Search" aria-label="Search" style="position:fixed;right:24px;top:12px;'
             'width:220px;padding:8px 12px;border:1px solid #bbb;border-radius:8px;font-size:15px">')
    # a dropdown and a file upload, like the forms on job portals: changes are logged too
    field += ('<div style="position:fixed;right:24px;top:56px;display:flex;gap:8px;align-items:center;font-size:14px">'
              '<label>Type <select id="kind" aria-label="Type"><option>-- Select --</option><option>Cover Letter</option>'
              '<option>Resume</option><option>Transcript</option></select></label>'
              '<input type="file" id="file" aria-label="Document"></div>')
    js += ("['kind','file'].forEach(id=>document.getElementById(id).addEventListener('change',e=>{"
           "log.push(id+':'+(id==='file'?e.target.files[0].name:e.target.value));document.title='changed · '+log.join(',')}));")
    js += ("document.getElementById('q').addEventListener('keydown',e=>{if(e.key==='Enter'){log.push('typed:'+e.target.value);"
           "document.title='typed #'+n+' · '+log.join(',')}});")
    PAGE.write_text(f"<!doctype html><meta charset=utf-8><title>Desk demo</title><style>{CSS}</style><h1>desk demo · seed {seed}</h1>{field}{buttons}<script>{js}</script>")


def title():
    from .ax import elements

    return elements("Safari")[1] or ""


def open_page(seed=None):
    """Write a fresh demo page and open it; returns the seed. Also for trying `desk do` on it."""
    seed = random.randrange(1000) if seed is None else seed
    RUNTIME.mkdir(exist_ok=True)
    page(TARGETS, seed)
    # its own new window, so practice clicks can't land on a real tab behind it; the ?seed loads it fresh
    url = f"file://{PAGE}?{seed}"
    subprocess.run([
        "osascript",
        "-e", "on run argv",
        "-e", 'tell application "Safari" to make new document with properties {URL:(item 1 of argv)}',
        "-e", 'tell application "Safari" to activate',
        "-e", "end run",
        url,
    ])
    return seed


def local_find(desc, app="Safari", width=1024):
    """Screen point of `desc` from a local Ollama vision model, looking only at `app`'s front window. Qwen3.5 answers
    in 0-1000 coordinates over the image. 2026-11-15: on the whole screen it went 7/12 at ~3.8s, pointing tiny icons
    at look-alikes in other apps; cropping to the window removes those and cuts image tokens. Reading the image is most
    of the time: 1024 wide = 843 tokens, ~3.5s, 12/12; 768 = 499 tokens, ~2s, but 9-10/12 (tiny icons mixed up);
    512 gave four guesses."""
    import urllib.request

    import pyautogui
    import Quartz

    w, h = pyautogui.size()
    # ponytail: the app's biggest window, since Safari also lists small untitled overlay windows on top; pick by
    # title or focus if two big windows ever compete
    wins = [x["kCGWindowBounds"] for x in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, Quartz.kCGNullWindowID)
            if x.get("kCGWindowLayer") == 0 and x.get("kCGWindowOwnerName") == app]
    b = max(wins, key=lambda b: b["Width"] * b["Height"], default={"X": 0, "Y": 0, "Width": w, "Height": h})
    box = (b["X"], b["Y"], b["X"] + b["Width"], b["Y"] + b["Height"])
    im = pyautogui.screenshot()
    k = im.width / w  # screenshot pixels per screen point
    im = im.crop(tuple(round(v * k) for v in box))
    buf = io.BytesIO()
    im.resize((width, round(im.height * width / im.width))).save(buf, "PNG")
    body = {"model": os.environ.get("DESK_LOCAL_MODEL", "qwen3.5:4b"), "stream": False, "think": False, "keep_alive": "10m",
            "options": {"temperature": 0, "num_predict": 20}, "messages": [{"role": "user", "images": [base64.b64encode(buf.getvalue()).decode()],
            "content": f'Locate {desc} in this screenshot. Reply only with JSON {{"point_2d": [x, y]}} giving its center.'}]}
    req = urllib.request.Request("http://localhost:11434/api/chat", json.dumps(body).encode(), {"Content-Type": "application/json"})
    out = json.loads(urllib.request.urlopen(req, timeout=120).read())["message"]["content"]
    import re

    m = re.search(r'point_2d"\s*:\s*\[\s*([\d.]+)\s*,\s*([\d.]+)', out)  # first point; it sometimes adds a label after
    if not m:
        raise ValueError(f"no point in the model's answer: {out[:80]!r}")
    x, y = float(m[1]), float(m[2])
    return box[0] + x / 1000 * (box[2] - box[0]), box[1] + y / 1000 * (box[3] - box[1])


def run(args):
    from . import desk

    mode = args[0] if args and args[0] in ("jev", "ui", "js", "local") else "jev"
    n = int(next((a for a in args if a.isdigit()), len(TARGETS)))
    seed = random.randrange(1000)
    targets = random.Random(seed).sample(TARGETS, n)
    RUNTIME.mkdir(exist_ok=True)
    page(targets, seed)
    subprocess.run(["open", "-a", "Safari", f"file://{PAGE}?{seed}"])
    desk.until([f"seed {seed}", "Safari", "--timeout", "10"])  # this run's page, not an older demo tab
    time.sleep(0.8)  # let the page paint before the first look
    rows, last = [], title()  # the starting title, so the first click has to change it
    for i, text, desc, _ in targets:
        t0 = time.time()
        if mode == "jev":
            problem = desk.find(desc)
            conf = json.loads((RUNTIME / "desk-found-conf.json").read_text())
            located = time.time()
            desk.click(*desk.point(["@"])[0], "left")
        elif mode == "local":
            x, y = local_find(desc)
            located, problem, conf = time.time(), None, None
            desk.click(x, y, "left")
        elif mode == "js":
            from . import desk_js

            dom = json.loads(desk_js.js(desk_js.READ))
            n_el = next((k for k, e in enumerate(dom["elements"], 1) if e["role"] == "button" and e["text"] == text), None)
            located, problem, conf = time.time(), None if n_el else "not in the DOM read", None
            if n_el:
                problem = desk_js.click(n_el, risky=True)  # a test page: its Send/Delete do nothing
        else:
            from . import ax

            _, _, found = ax.elements("Safari")
            # below Safari's toolbar, which has its own Share button
            e = next((e for e in found if e["role"] == "button" and e["text"] == text and e["y"] > PAGE_TOP), None)
            located, problem, conf = time.time(), None if e else "not in the accessibility tree", None
            if e:
                desk.click(e["x"], e["y"], "left")
        deadline, now = time.time() + 1, title()
        while now == last and time.time() < deadline:  # the title can lag the click a moment
            time.sleep(0.05)
            now = title()
        hit = now.startswith(f"hit {i} ") and now != last
        last = now
        rows.append({"target": desc, "hit": hit, "confidence": conf, "locate_s": round(located - t0, 2), "total_s": round(time.time() - t0, 2),
                     "note": problem or ("" if hit else now)})
        print(f"{'✓' if hit else '✗'} {desc:<30} locate {rows[-1]['locate_s']:.2f}s  total {rows[-1]['total_s']:.2f}s  {'' if conf is None else f'conf {conf:.2f}  '}{rows[-1]['note']}")
    hits = sum(r["hit"] for r in rows)
    print(f"\n{mode}: {hits}/{len(rows)} hit · median locate {statistics.median(r['locate_s'] for r in rows):.2f}s"
          f" · median per button {statistics.median(r['total_s'] for r in rows):.2f}s · seed {seed}")
    log = RUNTIME / "demo-log.jsonl"
    with log.open("a") as f:
        f.write(json.dumps({"when": time.strftime("%Y-%m-%d %H:%M"), "mode": mode, "seed": seed, "hits": hits, "rows": rows}) + "\n")
