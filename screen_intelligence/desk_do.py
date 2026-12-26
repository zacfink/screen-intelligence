"""desk do: Jev drives. Each step it sees the screen, the goal, what's been done, and the window's labelled elements,
and picks one move: click a labelled element, click a spot it points at, press a shortcut, type a text it was given,
or stop. Jev chooses and points; it doesn't write, so text to type goes in the step in double quotes
(then type "hello") or with --type.

  desk do "Click Save, then Share" [--app Safari] [--type "text"]... [--steps 15] [--allow-risky]
  desk do --roam [--steps 8]   no goal: Jev explores by itself with all its senses (desk_senses.py)

It stops by itself when Jev judges the goal done, when the next move looks like sending, submitting, deleting or
paying (those go back to Claude/Zac), when it repeats itself, or after --steps.
"""
import json
import re
import subprocess
import sys
import time
from pathlib import Path

import pyautogui

from . import RUNTIME, ax, desk, desk_moves, desk_senses

DONE_AT = 0.6  # Noul "has this step been done?" above this moves on to the next step
LOOKS_RISKY = "it looks like sending/submitting/deleting"  # the Mac app looks for these words to ask Zac
RISKY_AT = 0.5  # Noul "would the next move send/submit/delete/pay?" above this hands back
DISAGREE = 120  # screen points between the chosen label and where Jev points before the pointing wins
MAX_ELEMENTS = 60  # labelled clickables offered per step; more crowds the choice


def where(x, y, w, h):
    """A coarse place on screen, so two elements with the same label (Safari's Share vs the page's) can be told apart."""
    return ("top" if y < h / 3 else "middle" if y < 2 * h / 3 else "bottom") + "-" + \
        ("left" if x < w / 3 else "centre" if x < 2 * w / 3 else "right")


def element_at(x, y):
    """What's under a screen point, as 'button ☆', for the history after clicking a spot Jev pointed at."""
    from ApplicationServices import AXUIElementCopyElementAtPosition, AXUIElementCreateSystemWide

    err, e = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), x, y, None)
    if err or e is None:
        return ""
    role = ax.ROLES.get(ax.attr(e, "AXRole") or "", "")
    text = ax.label(e, role)
    return f"{role} '{text}'".strip() if text else ""


def flags(args, name):
    return [args[i + 1] for i, a in enumerate(args[:-1]) if a == name]


VALUE_FLAGS = ("--app", "--type", "--steps", "--title", "--only-url")  # flags that take a value


def task_of(args):
    """The plan: the first argument that is neither a flag nor a flag's value, wherever the flags are placed."""
    for i, a in enumerate(args):
        if not a.startswith("--") and (i == 0 or args[i - 1] not in VALUE_FLAGS):
            return a
    sys.exit('Usage: desk do "Click X, then type "hi"" [--app Safari] [--type TEXT] [--steps N] [--allow-risky]')


def step_spec(step, task, history, title, elements, texts, senses=None):
    actions = {"click_labelled": "Click one of the elements listed in `elements`.",
               "click_point": "Click something visible on `screen` that is not listed in `elements`.",
               "stuck": "Nothing available does `step`, or it needs a person (login, password, a choice only they can make)."}
    actions.update({f"key {name}": f"Press {combo} ({name})." for name, combo in desk.KEYS.items()})
    actions.update({f"type {i}": f"Type this text at the cursor: {t}" for i, t in enumerate(texts)})  # texts = --type + quoted
    questions = {
        "done": {"type": "noul", "instructions": "Judging by `screen` and `done_so_far`, has `step` been done?"},
        "risky": {"type": "noul", "instructions": "Would doing `step` send, submit, post, delete, buy or pay for something?"},
        "action": {"type": "choice", "instructions": "What single move does `step` on `screen`?", "criteria": actions},
        "point": {"type": "box", "instructions": "what to click to do `step`,"},
    }
    if elements:
        questions["element"] = {"type": "choice", "criteria": elements,
                                "instructions": "Which element in `elements` should be clicked to do `step`?"}
    state = {"step": step, "whole_task": task, "done_so_far": history or ["nothing yet"], "window": title, "elements": elements}
    if senses:  # the rest of the Mac (hearing, body) and memory of earlier runs, from desk_senses
        state.update(senses)
    return {"state": state, "questions": questions}


def plan(task):
    """The caller writes the order ("A, then B; C"); Jev only does one step at a time. Jev judges a step well but
    loses track of order when handed the whole task (it clicked the last button first). Quoted text isn't split."""
    parts, buf, quote = [], "", False
    for piece in re.split(r'("[^"]*"|“[^”]*”)', task):
        if piece[:1] in ('"', "“"):
            buf += piece
            continue
        bits = re.split(r",?\s*\bthen\b\s*|;\s*", piece, flags=re.I)
        buf += bits[0]
        for b in bits[1:]:
            parts, buf = parts + [buf], b
    return [p.strip(" ,.") for p in parts + [buf] if p.strip(" ,.")]


def quoted(step):
    """Text in double quotes inside a step is text to type: then type "weather in Kingston". Jev chooses and points
    but doesn't write, so this is how a step carries its words. Single quotes are left alone (don't, it's)."""
    return [m[0] or m[1] for m in re.findall(r'"([^"]+)"|“([^”]+)”', step)]


def picker_open():
    """Is a file picker up? Safari shows it as a sheet on its window (or, elsewhere, as a separate Open panel), so
    look for an AXSheet / an "Open" dialog rather than for buttons a web page could also have."""
    from ApplicationServices import AXUIElementCreateApplication

    app = AXUIElementCreateApplication(ax.front_app().processIdentifier())
    for window in ax.attr(app, "AXWindows") or []:
        if ax.attr(window, "AXSubrole") == "AXDialog" and (ax.attr(window, "AXTitle") or "") in ("Open", "Choose File"):
            return True
        if any(ax.attr(c, "AXRole") == "AXSheet" for c in ax.attr(window, "AXChildren") or []):
            return True
    return False


def attach(path):
    """Attach a file: open the page's file picker if it isn't up (Jev finds the Choose File/Browse button), then
    Go to Folder with the full path. Safari only opens a picker after a real click on the page, so the first try
    can fail; it says so and Zac clicks once."""
    if not Path(path).expanduser().exists():
        return None, f"no such file: {path}"
    if not picker_open():
        # Safari lists a file input as a button: "Choose File", or "no file selected" next to it
        _, _, found = ax.elements(ax.front_app().localizedName())
        button = next((e for e in found if e["role"] == "button"
                       and re.search(r"choose file|browse|no file selected|upload a file", e["text"], re.I)), None)
        if button:
            desk.click(button["x"], button["y"], "left")
        elif desk.find("the Choose File or Browse button for uploading a file"):
            return None, "couldn't find the Choose File button"
        else:
            desk.click(*desk.point(["@"])[0], "left")
        for _ in range(20):
            if picker_open():
                break
            time.sleep(0.1)
        else:
            return None, "the file picker didn't open (Safari wants one real click on Choose File first)"
    desk.do("key", ["cmd+shift+g"])
    time.sleep(0.6)
    desk.paste(str(Path(path).expanduser()))
    time.sleep(0.3)
    desk.do("key", ["return"])
    time.sleep(0.8)
    desk.do("key", ["return"])
    for _ in range(20):
        if not picker_open():
            return f"attached {Path(path).name}", None
        time.sleep(0.1)
    return None, "the file picker is still open; the path may be wrong"


KEY_NAMES = {"command": "cmd", "⌘": "cmd", "control": "ctrl", "⌃": "ctrl", "alt": "option", "opt": "option", "⌥": "option",
             "⇧": "shift", "esc": "escape", "enter": "return", "page down": "pagedown", "page up": "pageup",
             "delete": "backspace", "spacebar": "space", "+": "="}  # the Mac's Delete key is what pyautogui calls backspace


def key_press(step):
    """'press Command + N', 'press the down arrow 3 times' -> ('cmd+n', 1), ('down', 3); None if it isn't a key press."""
    m = re.fullmatch(r"(?:press|hit)\s+(?:the\s+)?(.+?)(?:\s+keys?)?(?:\s+(twice|\d+\s+times))?", step.strip(" ."), re.I)
    if not m:
        return None
    times = 1 if not m.group(2) else 2 if m.group(2).lower() == "twice" else int(m.group(2).split()[0])
    name = m.group(1).lower()
    combo = desk.KEYS.get(name) or "+".join(
        KEY_NAMES.get(k, k) for k in (re.sub(r"\s*(arrow|key)\s*", "", p.strip()) for p in re.split(r"(?<=.)\+(?=.)", name)))
    if times <= 30 and all(k in pyautogui.KEYBOARD_KEYS or k == "cmd" for k in combo.split("+")):
        return combo, times
    return None


def scroll(way):
    """Scroll the front window: macOS scrolls whatever is under the mouse, so put it over the middle first."""
    from ApplicationServices import (AXUIElementCreateApplication, AXValueGetValue, kAXValueCGPointType,
                                     kAXValueCGSizeType)

    window = ax.attr(AXUIElementCreateApplication(ax.front_app().processIdentifier()), "AXFocusedWindow")
    if window is not None:
        _, at = AXValueGetValue(ax.attr(window, "AXPosition"), kAXValueCGPointType, None)
        _, size = AXValueGetValue(ax.attr(window, "AXSize"), kAXValueCGSizeType, None)
        pyautogui.moveTo(at.x + size.width / 2, at.y + size.height / 2)
    desk.do("scroll", [way, "8"])
    time.sleep(0.4)


def direct(step, allow_risky=True, quick=False):
    """Steps that need no judgment run without asking Jev: type "text", press <key>, choose "Option" (in an open
    dropdown), attach "/path/file". Returns what was done, or None. A failed attach/choose raises StepFailed."""
    m = re.fullmatch(r'open\s+"(https?://[^"]+)"', step.strip(), re.I)
    if m:  # go to a page in the app's front window, then give it a moment to load
        subprocess.run([
            "osascript",
            "-e", "on run argv",
            "-e", 'tell application "Safari" to set URL of current tab of front window to (item 1 of argv)',
            "-e", "end run",
            "--", m.group(1),
        ])
        time.sleep(2.5)
        return f"opened {m.group(1)}"
    m = re.fullmatch(r'attach\s+(?:the\s+file\s+)?"([^"]+)"', step.strip(), re.I)
    if m:
        did, problem = attach(m.group(1))
        if problem:
            raise StepFailed(problem)
        return did
    m = re.fullmatch(r'(?:choose|pick|select)\s+"([^"]+)"(?:\s+in\s+.*)?', step.strip(), re.I)
    if m:  # an open native dropdown jumps to the item you type; return picks it
        desk.do("type", ["--keys", m.group(1)])
        time.sleep(0.2)
        desk.do("key", ["return"])
        return f"chose {m.group(1)!r}"
    m = re.fullmatch(r'type\s+["“](.*)["”]', step.strip(), re.I | re.S)  # greedy: the words can have quotes in them
    if m:
        problem = desk.type_checked(m.group(1), quick)
        if problem:
            raise StepFailed(problem)
        return f"typed {m.group(1)!r}"
    m = re.fullmatch(r"scroll\s+(up|down)\b.*", step.strip(), re.I)
    if m:
        scroll(m.group(1).lower())
        return f"scrolled {m.group(1).lower()}"
    if found := key_press(step):
        key, times = found
        if key.split("+")[-1] in ("return", "enter") and not allow_risky:
            if "+" in key:  # cmd+return sends mail, posts and messages; Jev's risk check only knows plain return
                raise StepFailed(f"{LOOKS_RISKY}: {key} often sends")
            if not (desk.focused("AXIdentifier") == "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD" or desk.focused("AXSubrole") == "AXSearchField"):
                return None  # return can submit a form: let Jev's risk check see it first (in a search box it only searches)
        for _ in range(times):
            desk.do("key", [key])
        return f"pressed {key}" + (f" {times} times" if times > 1 else "")
    return None


RUN = None  # set by desk train so its scoring can find this run's moves


def safari_url():
    """Safari's front tab URL, or "" if there's no page or Safari doesn't answer within a second (it doesn't while a menu
    is open). Read from the window itself, so nobody gets asked to let an app control Safari."""
    app = ax.front_app("Safari")
    if not app:
        return ""
    safari = ax.AXUIElementCreateApplication(app.processIdentifier())
    ax.AXUIElementSetMessagingTimeout(safari, 1)

    def page(element, depth=0):
        if ax.attr(element, "AXRole") == "AXWebArea":
            return str(ax.attr(element, "AXURL") or "")
        if depth < 15:
            for child in ax.attr(element, "AXChildren") or []:
                if url := page(child, depth + 1):
                    return url
        return ""

    window = ax.attr(safari, "AXFocusedWindow") or ax.attr(safari, "AXMainWindow")
    return page(window) if window else ""


def on_page(prefix):
    """Is Safari's front tab still `prefix`? While a dropdown menu is open Safari doesn't answer (blank URL), which
    isn't a different page, so a blank is retried for up to a second; only a real different URL counts as no."""
    for _ in range(3):
        url = safari_url()
        if url:
            return url.startswith(prefix)
    return True


def log_step(step, move, did, elements, title, a=None):
    """Every Jev-decided move, for later: enough runs of (step, screen elements, move, result, Jev's confidences)
    can tune thresholds, give Jev examples, or teach a picker. Stays local (runtime/ is gitignored)."""
    a = a or {}
    row = {"when": time.strftime("%Y-%m-%d %H:%M:%S"), "run": RUN, "window": title, "step": step, "move": move,
           "did": did, "elements": len(elements), "action_conf": a.get("action", {}).get("confidence"),
           "element_conf": a.get("element", {}).get("confidence"), "point_conf": a.get("point", {}).get("confidence"),
           "risky": a.get("risky"), "done": a.get("done")}
    with (RUNTIME / "do-log.jsonl").open("a") as f:
        f.write(json.dumps(row, ensure_ascii=False) + "\n")


class StepFailed(Exception):
    pass


def report(app_name, screen_h):
    """What's on screen now, as ~20 lines of text, so the next "now what" needs no screenshot: the window title,
    headings, messages (errors, missing, submitted...), fields and the page's buttons and links."""
    _, title, found = ax.elements(app_name)
    page = [e for e in found if e["y"] > 90]  # below the browser's tab and tool bars
    words = re.compile(r"error|required|missing|invalid|success|submitted|thank|attention|warning|failed|uploaded", re.I)
    lines = [f"now: {title}"]
    lines += [f"  # {e['text']}" for e in page if e["role"] == "heading"][:5]
    lines += [f"  ! {e['text']}" for e in page if e["role"] == "text" and words.search(e["text"])][:6]
    lines += [f"  [{e['role']}] {e['text']}" for e in page if e["role"] in ("field", "textarea", "popup", "combo", "checkbox", "radio")][:8]
    actions = [e["text"] for e in page if e["role"] in ("button", "link") and e["text"]]
    if actions:
        lines.append("  buttons/links: " + " · ".join(dict.fromkeys(actions[-14:])))
    print("\n".join(lines))


def look(app_name, screen_w):
    """Screenshot and the window's labelled elements, read at the same time (~0.2s instead of ~0.4s one after the other)."""
    from concurrent.futures import ThreadPoolExecutor

    with ThreadPoolExecutor(2) as pool:
        shot, tree = pool.submit(pyautogui.screenshot), pool.submit(ax.elements, app_name)
        full = shot.result()
        full.resize((desk.MAX_SIDE, round(full.height * desk.MAX_SIDE / full.width))).save(RUNTIME / "do.png")
        return full, tree.result()


def pick(answer):
    """Jev's chosen move, but not a timid `stuck`: when it's under 60% sure, take the best real move instead."""
    probs = answer["probabilities"]
    if answer["choice"] == "stuck" and probs.get("stuck", 1) < 0.6:
        return max((m for m in probs if m != "stuck"), key=probs.get, default="stuck")
    return answer["choice"]


RECIPES = Path(__file__).resolve().parent.parent / "recipes"


def recipe(args):
    """desk recipe list | show NAME | NAME key=value...: a saved plan (one step per line, # comments, {blanks}),
    filled in and run with desk do. Built from a flow that worked once, so repeats need no decisions."""
    if not args or args[0] == "list":
        for f in sorted(RECIPES.glob("*.txt")):
            print(f"{f.stem:16} {next((l[2:] for l in f.read_text().splitlines() if l.startswith('# vars:')), '')}")
        return None
    if args[0] == "show":
        if len(args) < 2 or not (RECIPES / f"{args[1]}.txt").exists():
            return "usage: desk recipe show NAME (`desk recipe list` has the names)"
        print((RECIPES / f"{args[1]}.txt").read_text())
        return None
    path = RECIPES / f"{args[0]}.txt"
    if not path.exists():
        return f"no recipe {args[0]!r}; `desk recipe list`"
    values = dict(a.split("=", 1) for a in args[1:] if "=" in a and not a.startswith("--"))
    steps = [l.strip() for l in path.read_text().splitlines() if l.strip() and not l.startswith("#")]
    missing = sorted({v for l in steps for v in re.findall(r"{(\w+)}", l)} - values.keys())
    if missing:
        return f"recipe {args[0]} needs: " + ", ".join(f"{m}=..." for m in missing)
    plan = "; ".join(re.sub(r"{(\w+)}", lambda m: values[m.group(1)], l) for l in steps)
    extra = [a for a in args[1:] if a.startswith("--")]
    if re.search(r"^# allow-risky", path.read_text(), re.M):  # a recipe with no final Submit/Send step in it
        extra.append("--allow-risky")
    return run([plan] + extra)


def run(args):
    """Run the plan, then always print what's on screen, so the caller's next move needs no screenshot."""
    if "--roam" in args:  # no goal: Jev looks around by itself (desk_senses)
        return desk_senses.roam(args)
    task = task_of(args)
    title = (flags(args, "--title") or [task[:60] + ("…" if len(task) > 60 else "")])[0]
    desk.stop_requested()  # an old Stop click doesn't count for this run
    desk.status("running", title, "Starting", 0, 1 if "--one-step" in args else len(plan(task)))
    try:
        problem = _run(args)
    except SystemExit as e:  # desk refused (a password field)
        problem = f"Stopped: {e}"
    desk.status("stopped" if problem else "done", title, problem or "All steps done")
    if problem:
        print(problem)
    report((flags(args, "--app") or ["Safari"])[0], pyautogui.size()[1])
    return "stopped" if problem else None


def _run(args):
    task = task_of(args)
    app_name = (flags(args, "--app") or ["Safari"])[0]
    texts = flags(args, "--type")
    budget = int((flags(args, "--steps") or [15])[0])
    # --user-confirmed: the Mac app passes this after a person pressed "Do it" for this exact step. One step only, so a
    # yes to one thing never covers the next. Not for agents: they ask in chat and leave the click to the person.
    confirmed = "--user-confirmed" in args
    allow_risky = confirmed or "--allow-risky" in args  # lets planned return/submit keys through; risky clicks still stop
    # --only-url PREFIX: every step first checks Safari's front tab is still that page. desk train uses it so practice
    # can't touch a real site (2026-10-17 it clicked "Cancel Application" on MyCareer when the demo didn't load)
    only_url = (flags(args, "--only-url") or [None])[0]
    desk.do("open", [app_name])
    desk.jev_start()
    screen_w, screen_h = pyautogui.size()
    history, moves, left_at = [], 0, None
    # --one-step: the task is a single step as written, so "then", ";" and quotes inside text to type stay as they are
    steps = [task.strip()] if "--one-step" in args else plan(task)
    if confirmed and len(steps) != 1:
        return "Stopped: --user-confirmed covers one step at a time"
    for s_i, step in enumerate(steps, 1):
        tries, dead_clicks = [], 0
        t0 = time.time()
        if desk.stop_requested():
            return f"Stopped before step {s_i} ({step}): you chose Stop in the menu bar"
        desk.status("running", None, step, s_i, len(steps))
        if only_url and not on_page(only_url):
            return f"Stopped before step {s_i} ({step}): the front tab isn't {only_url} any more"
        try:
            did = ax.front_app().localizedName() == app_name and direct(step, allow_risky, quick="--one-step" in args)
        except StepFailed as e:
            return f"Step {s_i} ({step}) failed: {e}"
        if did:
            moves += 1
            history.append(f"step {s_i} ({step}): {did}")
            print(f"{s_i}. {step} → {did} · {time.time() - t0:.2f}s (no look needed)")
            continue
        mk, learned = desk_moves.key(app_name, step), None  # move brain: replay a known move, learn a new one
        while True:
            if moves >= budget:
                return f"Ran out of moves ({budget}) on step {s_i}: {step}"
            if only_url and not on_page(only_url):
                return f"Stopped before step {s_i} ({step}): the front tab isn't {only_url} any more"
            now = pyautogui.position()
            if left_at and abs(now[0] - left_at[0]) + abs(now[1] - left_at[1]) > 3:
                return f"Stopped before step {s_i} ({step}): you moved the mouse, so it's yours"
            if ax.front_app().localizedName() != app_name:
                return f"Stopped before step {s_i} ({step}): {app_name} isn't in front any more (you switched apps?), so keys would go astray"
            t0, clicked, changed = time.time(), "", False
            full, (_, title, found) = look(app_name, screen_w)
            k = full.width / screen_w
            did = None if tries else desk_moves.replay(mk, title, found, screen_w, screen_h, allow_risky)
            if did:  # no Jev call: this step worked before, in this run or an earlier one
                moves += 1
                history.append(f"step {s_i} ({step}): {did}")
                desk_senses.remember("goal", title, did)
                print(f"{s_i}. {step} → {did} · {time.time() - t0:.2f}s")
                break
            on_screen = [(i, e) for i, e in enumerate(found) if e["role"] in desk.CLICKABLE and e["text"]
                         and 0 <= e["x"] < screen_w and 0 <= e["y"] < screen_h][:MAX_ELEMENTS]
            elements = {f"#{i + 1}": f"{e['role']} {e['text']} ({where(e['x'], e['y'], screen_w, screen_h)})" for i, e in on_screen}
            typeable = texts + quoted(step)
            senses = {"senses": desk_senses.sense(title), "memory": desk_senses.recall(6)}
            a = desk.jev("raw", json.dumps(step_spec(step, task, history, title, elements, typeable, senses)), RUNTIME / "do.png")
            if tries and a["done"] >= DONE_AT:  # a step counts as done only after a move made for it
                break
            move = pick(a["action"])
            if move == "stuck":
                return f"Jev is stuck on step {s_i} ({step}): it needs a person, or nothing on screen does it"
            # --allow-risky only lets a planned return/submit key through; a risky-looking click always stops
            # (on an already-submitted posting the button near "Apply" is "Cancel Application")
            if a["risky"] >= RISKY_AT and not confirmed and (move.startswith("click") or (move == "key submit" and not allow_risky)):
                return f"Stopped before step {s_i} ({step}): {LOOKS_RISKY} (risky {a['risky']:.2f}); that's Zac's call"
            e = found[int(a["element"]["choice"][1:]) - 1] if "element" in a else None
            b = a["point"]["box"]
            px, py = (b["left"] + b["right"]) / 2 * screen_w, (b["top"] + b["bottom"]) / 2 * screen_h
            if move == "click_labelled" and e and a["point"]["confidence"] >= desk.MIN_CONFIDENCE \
                    and abs(px - e["x"]) + abs(py - e["y"]) > DISAGREE:
                # where Jev points on screen isn't where its chosen label is. Labels can mislead (the accessibility
                # tree listed Safari's Share but not the page's), so the pixels win.
                move = "click_point"
            if move == "click_labelled" and e:
                changed = desk.click(e["x"], e["y"], "left")
                did, clicked = f"clicked the {e['role']} '{e['text']}'", e["text"]
                learned = ("click", e["role"], e["text"])
            elif move.startswith("click"):  # a spot Jev points at, sharpened on a close-up like desk find
                box = (b["left"] * full.width, b["top"] * full.height, b["right"] * full.width, b["bottom"] * full.height)
                better = desk.zoom(full, box, desk.CLOSE_UP, "what to click to " + step, 2)
                l, t, r, bt = better[0] if better else box
                x, y = (l + r) / 2 / k, (t + bt) / 2 / k
                changed = desk.click(x, y, "left")
                name = element_at(x, y)
                clicked = name.split("'")[1] if "'" in name else ""
                did = f"clicked the {name}" if name else f"clicked the spot at ({round(x)}, {round(y)}) ({where(x, y, screen_w, screen_h)})"
                learned = ("point", x / screen_w, y / screen_h, title)
            elif move.startswith("key "):
                desk.do("key", [desk.KEYS[move[4:]]])
                did = f"pressed {desk.KEYS[move[4:]]} ({move[4:]})"
                learned = ("key", desk.KEYS[move[4:]])
            else:  # type N
                desk.natural_type(typeable[int(move[5:])])
                learned = None  # the words change between tasks; typing steps run without Jev anyway
                did = f"typed {typeable[int(move[5:])]!r}"
            moves += 1
            history.append(f"step {s_i} ({step}): {did}")
            tries.append(did)
            log_step(step, move, did, elements, title, a)
            desk_senses.remember("goal", title, did)
            print(f"{s_i}. {step} → {did} · {time.time() - t0:.2f}s" + (f"  [{move}]" if "--why" in args else ""))
            if clicked and (clicked.lower() in step.lower() or (changed and step.lower().startswith("click"))):
                break  # a "click X" step whose click hit X by name or visibly did something: done (asking again clicked twice)
            dead_clicks += move.startswith("click") and not changed
            if dead_clicks >= 2:  # one dead click gets a fresh look and a second try; two means it isn't landing
                return f"Stopped at step {s_i} ({step}): two clicks changed nothing on screen ({did}), so it isn't landing"
            if len(tries) >= 3 and len(set(tries[-3:])) == 1:
                return f"Stopped: step {s_i} did the same thing three times ({did}), so it isn't working"
            left_at = tuple(pyautogui.position())
            if not changed:
                time.sleep(0.15)  # a click already waited for the screen to change; keys and typing get a moment
        if len(tries) == 1 and learned:  # one move did the whole step: worth doing again from memory
            desk_moves.learn(mk, learned)
    print(f"done: {len(steps)} steps in {moves} moves")
