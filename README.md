![A form with every control outlined and numbered. Four are yellow. Submit is red, marked "stops and asks first"](docs/cover.png)

# Screen Intelligence

Hands and eyes for an AI on a Mac. It can read what's on screen, click, type and fill in forms. When it gets to Submit, it stops and waits for a person.

[![tests](https://github.com/zacfink/screen-intelligence/actions/workflows/tests.yml/badge.svg)](https://github.com/zacfink/screen-intelligence/actions/workflows/tests.yml)

The tool is a command called `desk`. [Claude Code](https://claude.com/claude-code) decides what should happen. A small, fast model, [Jev](https://typesafe.ai) by TypeSafe, does the looking and clicking. It has filled in a real internship application (the search, three uploads, the document package) and left Submit to me.

![desk working through nine steps on a test page in real time](docs/desk-demo.gif)

*Real time, nine steps: type a search, pick "Resume" from a dropdown, then click Save, the star, Share and the tiny ? button.*

## See

It reads an app's buttons, fields and labels as text first, which is exact and free. If the app draws its own pixels, Jev looks at the screen instead.

```
$ desk see "Did the form submit?"      a yes or no, as a probability
$ desk find "the blue Submit button"   where it is
```

A yes or no costs about 10 tokens. A screenshot costs about 1,200.

## Decide

```mermaid
flowchart LR
  plan(["Claude Code<br/>writes a plan"]) --> look["Jev finds<br/>the next thing"] --> ask{"Risky<br/>or unsure?"}
  ask -- no --> act["Click or type,<br/>check it changed"] -- next step --> look
  ask -- yes --> stop(["Stop and ask"])
  act -- done --> report["Short text report"] --> plan
```

Plain steps, like typing or pressing a key, skip the looking.

- **Accessibility first.** `desk ui` reads an app's buttons, fields and labels as text (exact and free). Pixels
  (`desk find`, Jev's Box question) are the fallback for apps that draw their own UI, and when a label points
  somewhere other than where Jev sees the target, the pixels win.
- **Short-term memory.** A confident find is kept for 20 seconds in `runtime/desk-memory.json`. Asking again
  reuses it only if the same app is in front, the same window is under it, and that window looks the same (the
  click change check). Any click, key, type, scroll or open forgets it; nothing outlives the 20 seconds.
- **Two-pass find.** Jev boxes the target on the whole screen, then again on a close-up crop around that box,
  which is about twice as exact.
- **Safety.** Every step checks for risky moves (send, submit, delete, pay) and stops before them. It stops if you
  move the mouse or switch apps, refuses unsure clicks, and can be pinned to one page (`--only-url`) so practice
  runs can't touch a real tab. Slam the mouse into a screen corner to abort anything (pyautogui's fail-safe).

## Do

```bash
desk ui [--find TEXT] [App]          # the window's buttons, fields and labels as numbered lines
desk see "Did the form submit?"      # Jev: yes/no about the screen, as a probability
desk find "the blue Submit button"   # Jev: where it is; then `desk click @`
desk highlight "the Wi-Fi icon"      # screenshot with a red box around it, opened in Preview
desk shot                            # 1280-wide screenshot with a grid, for when text isn't enough
desk click #N | @ | X Y              # click an element, the last find, or a point
desk type [--natural] "text"         # paste, or type key by key like a person
desk run "click #4; type hi; key return"   # several steps, stops on the first that doesn't take
desk do "Click X, then type "hi", then press return"   # Jev drives a written plan, step by step
desk recipe NAME key=value...        # a saved plan with blanks, e.g. recipes/quip-apply.txt
desk demo [jev|ui|js|local]          # scored test page of random buttons (local = Ollama, no cloud)
desk train [N]                       # N random practice tasks on the demo page, every move scored
```

[docs/desk.md](docs/desk.md) explains batching and how it checks that a click did something.

## How good is it?

Measured with `desk demo` and `desk train`, a test page of 12 buttons, from big to tiny, in random places.

| | |
|---|---|
| Find a button from pixels (`desk find`) | 47 of 48 hit, ~0.6 s each |
| Click a button chosen from the accessibility tree | 39 of 39 right |
| One step of an agent run (`desk do`) | ~1.2 s per click, typing ~100 wpm |
| Yes/no question about the screen (`desk see`) | ~1 s, ~10 tokens instead of a ~1,200-token screenshot |
| The same `desk find` again within 20 s, screen unchanged | ~0.6 s instead of ~1.25 s (remembered, no Jev) |
| Find a button with a local model, no cloud (`desk demo local`, qwen3.5:4b via Ollama, M3 Pro) | 12 of 12 hit, ~3.5 s each |

It knows when it's wrong. Misses come with low confidence (about 0.1, against 0.8 for hits), so `find` refuses to click under 0.6.

## Set it up

macOS only. It's set up for my machine, so expect to adjust paths:

- Python 3.10 with `requirements.txt`.
- Jev runs in its own Python 3.12 venv at `~/.venvs/typesafe` with `typesafe-sdk` 0.7.5+, and needs
  `TYPESAFE_API_KEY`. Images and Box are TypeSafe beta features, so desk asks for `jev-1.14.0` by name.
- Safari page commands normally use the front window's active tab. Set `DESK_JS_TAB` to a URL substring (for
  example `linkedin.com`) to pin `desk js` to a matching tab when other Safari windows are open. The match is
  against the current tab URL; clear the variable to return to the front tab.
- `bin/desk` runs it from anywhere: `ln -s "$PWD/bin/desk" ~/.local/bin/desk`, and set `DESK_PYTHON` to the Python
  that has `requirements.txt` installed. After 5 idle minutes it shows a notification and
  waits 3 seconds before taking the mouse.
- Grant Screen Recording and Accessibility to whatever runs it (for Claude Code: `ClaudeCode.app`).

Tests (nothing touches the real mouse or the network; CI runs them on macOS; run from the repo root):

```bash
python -m unittest
```

## Or skip the terminal

`sh app/build.sh` builds one small glass bar (SwiftUI, macOS 14+) into `~/Applications`. Press ctrl+option+space, say what
you want ("find out how tall the CN Tower is and put it in a note"), press Return. It works in a loop: look at the app
you're using, do a few steps with `desk do`, look again, and change course if something failed.

- Anything that looks like sending, deleting, submitting or paying asks first: **Y** does it, **N** doesn't. Each yes covers one step.
- Escape stops it. Nothing is typed into password fields. In a terminal, every command asks first.
- The model is Gemini, Claude or Codex through their command-line tools, an API key, or a local Ollama model. They only
  look and answer: their own tools are off, so every action goes through the rules above.
- The model gets a picture of the app you're using, not the whole screen. An `ollama:` one keeps that on your Mac, but the small ones only manage simple jobs.
  Finding what to click still goes through Jev, which sees the whole screen, as in `desk do`.
- It needs `~/.local/bin/desk` (see [Set it up](#set-it-up)) and its own Screen Recording and Accessibility permissions. On macOS 27,
  Accessibility is under Privacy & Security > System & App Protection Override: press +, then pick the app. Cmd+, in the bar opens Settings.

Test it without the bar: `ScreenIntelligence --selftest`, or `--ask "what you want"` (it answers no to every question).

## Where it started

`python -m screen_intelligence "Open Safari and search for the weather in Kingston"` runs the original
experiment (built on GPT-4o, now on newer OpenAI models): the model describes a screenshot, plans steps from a fixed action vocabulary
(`screen_intelligence/action_list.json`), acts, compares before/after screenshots and replans on failure. It
needs an OpenAI key and Tesseract (OCR fallback). It's a prototype: coordinates come from a text description of
the screen, so they're guesses, and which steps ask for confirmation is up to the model. Its pieces are `agent.py`,
`llm.py`, `models.py`, `actions.py`, `ocr.py` and `screenshots.py`; desk's are `desk.py`, `desk_do.py`,
`jev_look.py`, `desk_demo.py`, `desk_train.py` and `jev_type.py`.

## Rough edges

- `desk do` is for routine clicking through known screens. Jev judges one step well but loses track of order, so
  the plan has to come from the caller.
- Safari only opens a file picker after one real click on the page in some cases; `attach` says so when it happens.
- `desk jevtype` (Jev writing text one word at a time) works, but the grammar is rough. It's an experiment.

MIT licensed.
