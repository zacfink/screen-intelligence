"""Read the frontmost window's accessibility tree: the buttons, fields and labels apps publish for
screen readers. Text instead of pixels, and exact positions instead of guessed ones."""
import time

from AppKit import NSWorkspace
from ApplicationServices import (
    AXUIElementCopyAttributeValue,
    AXUIElementCopyMultipleAttributeValues,
    AXUIElementCreateApplication,
    AXUIElementSetAttributeValue,
    AXUIElementSetMessagingTimeout,
    AXValueGetValue,
    kAXValueCGPointType,
    kAXValueCGSizeType,
)

ROLES = {  # AX role -> short name; anything else is walked through but not listed
    "AXButton": "button", "AXTextField": "field", "AXTextArea": "textarea", "AXSearchField": "search",
    "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "popup", "AXComboBox": "combo",
    "AXLink": "link", "AXMenuButton": "menu", "AXTab": "tab", "AXSlider": "slider", "AXStaticText": "text",
    "AXHeading": "heading", "AXMenuItem": "item",
}
MAX_NODES = 4000  # walk budget, so a huge web page can't hang
MAX_TEXT = 60
LABELS = ["AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue", "AXHelp"]
READ = ["AXRole", "AXPosition", "AXSize", "AXChildren"] + LABELS


def attr(element, name):
    err, value = AXUIElementCopyAttributeValue(element, name, None)
    return value if err == 0 else None


def read(element):
    """Everything the walk needs from one element in one round trip to the app; asking one attribute at a time was
    2-7x slower (2026-12-29). A missing attribute comes back as an error object, never a string, size or list."""
    err, values = AXUIElementCopyMultipleAttributeValues(element, READ, 0, None)
    return dict(zip(READ, values)) if err == 0 and values else {}


def frame(element, got=None):
    got = got or {name: attr(element, name) for name in ("AXPosition", "AXSize")}
    pos, size = got.get("AXPosition"), got.get("AXSize")
    if pos is None or size is None:
        return None
    ok, p = AXValueGetValue(pos, kAXValueCGPointType, None)
    ok2, s = AXValueGetValue(size, kAXValueCGSizeType, None)
    return (p.x, p.y, s.width, s.height) if ok and ok2 else None


def label(element, role, got=None):
    for name in LABELS:
        value = got.get(name) if got else attr(element, name)
        if isinstance(value, str) and value.strip():
            text = " ".join(value.split())
            return text if len(text) <= MAX_TEXT else text[:MAX_TEXT - 1] + "…"
    return ""


def front_app(name=None):
    apps = NSWorkspace.sharedWorkspace().runningApplications()
    if name:
        return next((a for a in apps if a.localizedName() == name), None)
    return NSWorkspace.sharedWorkspace().frontmostApplication()


def elements(app_name=None, repeats=False):
    """Visible, labelled elements of the app's focused window, in reading order. A label seen twice is listed once,
    unless `repeats` (a click by label has to know there are two)."""
    app = front_app(app_name)
    if app is None:
        raise SystemExit(f"No running app called {app_name!r}.")
    root = AXUIElementCreateApplication(app.processIdentifier())
    # Chrome and Electron apps only build their web accessibility tree when asked to
    if AXUIElementSetAttributeValue(root, "AXManualAccessibility", True) == 0 and attr(root, "AXManualAccessibility") is not True:
        time.sleep(0.5)
    window = attr(root, "AXFocusedWindow") or attr(root, "AXMainWindow")
    if window is None:
        raise SystemExit(f"{app.localizedName()} has no window to read.")
    bounds = frame(window)
    if bounds is None:
        raise SystemExit(f"{app.localizedName()}'s window doesn't report a size, so it can't be read.")
    wx, wy, ww, wh = bounds

    found, stack, seen = [], [window], 0
    while stack and seen < MAX_NODES:
        element = stack.pop()
        seen += 1
        got = read(element)
        role = got.get("AXRole")
        f = frame(element, got) if got else None
        if role == "AXRow" and f and f[3] > 0 and (f[1] >= wy + wh or f[1] + f[3] <= wy):
            continue  # scrolled out of sight, and so is everything in it
        if role in ROLES and f and f[2] > 0 and f[3] > 0:
            x, y, w, h = f
            cx, cy = x + w / 2, y + h / 2
            text = label(element, role, got)
            if wx <= cx <= wx + ww and wy <= cy <= wy + wh and (text or role != "AXStaticText"):
                found.append({"role": ROLES[role], "text": text, "x": round(cx), "y": round(cy)})
        children = got.get("AXChildren")
        if role in ("AXTable", "AXOutline"):  # Mail lists every message (4,405) as a child, 14 of them on screen
            rows = attr(element, "AXVisibleRows")
            if rows:
                header = attr(element, "AXHeader")
                children = ([header] if header is not None else []) + list(rows)
        if hasattr(children, "__len__"):
            stack.extend(reversed(children))

    found.sort(key=lambda e: (round(e["y"] / 8), e["x"]))  # rows, then left to right
    deduped, labels = [], set()
    for e in found:  # labels repeat a lot (a button's text child, a heading shown twice)
        if e["text"] and e["text"] in labels and not repeats:
            continue
        labels.add(e["text"])
        deduped.append(e)
    return app, attr(window, "AXTitle") or "", deduped


def bring_to_front(pid):
    """Elements can sit under another window (the terminal, usually), so raise their app before clicking."""
    from AppKit import NSRunningApplication

    app = NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
    if app and not app.isActive():
        app.activateWithOptions_(0)
        time.sleep(0.3)
