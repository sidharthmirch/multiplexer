# The network logos

Each file is a 24 x 24 rounded square (corner 5.4) in the network's colour, with the network's
glyph in white on it, drawn at 144 x 144 pixels. The squares and the placement are ours (2026-11-02).

Keep these PNG. Exact decodes an SVG on a background thread that never commits its Core Animation
transaction, and with two such threads leaving a chat can freeze the app for good. The vector
drawings are in git up to `e0f4c30d` (`assets/networks/*.svg`).

The glyphs:

| File | Glyph | Licence |
|---|---|---|
| `whatsapp.png`, `instagram.png`, `messenger.png`, `telegram.png`, `signal.png`, `discord.png` | [Simple Icons](https://simpleicons.org) 16.36.0 (npm `simple-icons`); Telegram's plane is the hole of its circle glyph, drawn alone | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `linkedin.png` | `linkedin-in` from [Font Awesome Free](https://fontawesome.com) 7.3.1, by Fonticons, Inc. Changed: drawn in white on a square. Simple Icons has no LinkedIn icon. | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |

`matrix.png` is ours (2026-11-02): a plain speech bubble on iOS's system grey (`#8E8E93`), for the
filter sheet's row of chats that no bridge serves. It is not the Matrix logo, so it names no brand.

Colours: Simple Icons' brand colours (WhatsApp `#25D366`, Telegram `#26A5E4`, Signal `#3B45FD`,
Discord `#5865F2`), LinkedIn's `#0A66C2`, and gradients close to Instagram's and Messenger's app
icons.

`imessage.png` is ours: a white speech bubble on iOS blue (`#007AFF`) for verified iMessage chats.

The logos are their owners' trademarks. The licences above cover the drawings, not the marks.
The app shows a logo only to say which network a chat comes from.
