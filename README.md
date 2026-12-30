![desk typing a search, picking from a dropdown and clicking buttons on a test page](docs/desk-demo.gif)

# Screen Intelligence

**Alpha:** it works, but it's rough and features may be missing.

Hands and eyes for an AI on a Mac. It reads the screen, clicks, types and fills in forms. When it gets to Submit, it stops and asks you.

That's it above, in real time. It has also filled in a real internship application, uploads included, and left Submit to me.

```bash
desk ui --find Submit                     # what's on screen, as text
desk find "the blue Submit button"        # or by how it looks
desk do 'Click Name, then type "Ada"'     # several steps from one sentence
```

- **It hits what it aims at:** 47 of 48 buttons on a test page, tiny ones included.
- **It stops** before anything that sends, submits, deletes or pays.
- **You're in charge.** Move the mouse and it lets go.

## Try it

macOS only, and it's set up for my Mac, so expect to change some paths. Claude Code plans the steps. [Jev](https://typesafe.ai) finds things on screen, and needs a TypeSafe key.

[Set it up](docs/details.md#set-it-up) · [Every command](docs/desk.md) · [How it works and how well](docs/details.md) · [MIT licensed](LICENSE)
