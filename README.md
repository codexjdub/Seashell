# Seashell

A shelf for your Mac that slides down from under the menu bar. Drop files, folders, text, links and pictures on it, keep notes beside them, and drag them back out whenever you need them.

Everything lives as ordinary files in `~/Documents/Seashell`, so iCloud syncs it to your other Macs and Finder can always see it. You can choose another folder in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" alt="Seashell's panel below the menu bar: shelf tabs Main, Trip and Work above a picture, a stack of five pictures, a text snippet, a color code on its color, a link, a PDF, a moodboard and a folder, with a list of notes in four colors and an open grocery list on the right">
</picture>

## Download

Seashell needs macOS 26 or later, on Apple silicon or Intel.

1. Download `Seashell-<version>.zip` from the [latest release](https://github.com/codexjdub/Seashell/releases/latest) and open it.
2. Move Seashell to your Applications folder.
3. Open it. The first time, macOS says **“Seashell.app” Not Opened**, because Seashell isn't notarized by Apple. Click **Done**, not Move to Trash.
4. Open System Settings ▸ Privacy & Security, scroll down to Security, click **Open Anyway** next to the message about Seashell, and confirm.

After that it opens normally. Its icon appears in the menu bar, and a welcome window shows how to reach it.

## What it does

- **Shelves.** Stash things on Main, or make as many shelves as you like. Drag tabs to reorder them.
- **Files move in, copies come out.** A file dropped on a shelf moves there, as it would in Finder, and **Put Back** returns it to where it came from. Dragging an item out drops a copy and leaves it on the shelf.
- **Text, links and pictures become files.** Text is saved as a `.txt` named by its first few words, a link as a `.webloc`, and picture data as a `.png`. Text and links drag back out as their words or address, so they drop straight into text fields and browsers. A text that's only a color code, like `#FF7A59`, shows as that color.
- **Stacks.** Several things dropped or pasted at once stay together as one pile, named for the folder they came from ("Beach day") or the first of them ("Sunset and 4 more"). Move the pointer across it to flip through what's inside, or double-click to fan it open.
- **Notes.** Plain-text notes next to your shelves, each saved as a Markdown file. The first line is the title. Give them colors, pin the ones you use most to the top of the list, and keep to-do lists in them.
- **Grab shelf.** Hold ⌥ and shake the pointer to see your 8 newest items, ready to drag out.
- **Tear-off shelves.** Drag a shelf's tab out of the panel to keep that shelf in its own small floating window. Drag its edges or corners to make it bigger or smaller, a column or row of tiles at a time. Click its pin to make it an ordinary window: other windows can cover it, and it stays on one desktop instead of showing on all of them. Clicking it brings it back to the front.

## Opening it

- **Pull down at the top edge.** With the pointer at the very top of the screen, scroll down: two fingers on a trackpad, or the mouse wheel. Push up to close.
- **Keyboard shortcut.** ⌃⌥S from any app. Settings offers ⌃⌥⌘S and ⌃⌥Z too, or Off.
- **Menu bar icon.** Click it and choose Open Seashell, New Note, a shelf, or All Notes.
- **Hold a drag at the top edge** for half a second while dragging something.

It closes on a click elsewhere, Esc, pushing up, or the same shortcut. The pin keeps it open.

**Take it out as a window.** The top button beside the panel turns it into an ordinary window: drag an empty spot around the shelves and notes (beside the tabs, say) to move it, and any edge to resize it. Dragging across empty space among your items still selects them. Other windows can cover it, and it stays on the desktop where you put it; clicking it brings it back to the front, and so do pulling down, the shortcut or Open Seashell in the menu, on the desktop you're on, and the shortcut again closes it. The pin keeps it above every other window, on every desktop. The same button puts it back under the menu bar; closing it does too, for next time. If it's out when Seashell quits, it comes back where it was.

## Getting things in

- **Drag onto the panel**, or onto a shelf's tab. Several things at once land as one stack; if you'd rather have them separate, turn off "Keep them together in a stack" in Settings.
- **Shake while dragging.** A small shelf pops up by the pointer with a drop zone for each shelf.
- **Drop onto the menu bar icon.** It goes into Main.
- **From Finder or any app.** Right-click files or selected text and choose Services ▸ **Stash in Seashell** to put them in Main, or **New Seashell Note** to make a note of the text.
- **Paste.** ⌘V in the panel stashes what's on the clipboard. Files are copied in and the originals stay.
- **Screenshots.** Press ⇧⌘5. In the toolbar near the bottom of the screen, click Options, choose Other Location… and pick Documents ▸ Seashell ▸ Stash ▸ Main (or Seashell ▸ Stash ▸ Main in the folder you chose).

Anything over 1 GB asks first, since everything in Stash uploads to iCloud. Change the limit in Settings.

## Working with items

| | |
|---|---|
| See a name or text that's cut off, or a link's address | Hold the pointer over it |
| Preview | Space (arrow keys move through items) |
| Open | Double-click, or ⌘O |
| Flip through a stack | Move the pointer across it |
| Fan a stack open | Double-click it (again, or Esc, gathers it) |
| Spread a stack out on the shelf | Right-click it and choose Unstack |
| Copy to the clipboard | ⌘C |
| Move to the Trash | ⌘⌫ |
| Move to another shelf | Drag it onto that shelf's tab |
| Undo the last drop, paste or move | ⌘Z (a file goes back where it came from) |
| More | Right-click: Open, Quick Look, Show in Finder, Copy, Paste, Rename…, Put Back, Move to Trash |

Seashell never deletes anything permanently: removed items go to the Trash.

## Notes

- **A new note from any app.** ⌃⌥N opens the panel on an empty note, ready to type. Settings offers ⌃⌥⌘N too, or Off. New Note is also in the menu bar icon's menu, and ⌘N makes one in the panel.
- **Colors.** Right-click a note and choose Color: yellow, pink, purple, blue, green or gray.
- **Arrange your notes.** Drag a note up or down the list to move it; it stays where you put it. New notes go on top.
- **Pin a note** to the top of the list: right-click it and choose Pin.
- **To-dos.** Start a line with `- [ ]` and click the box to tick it. Return starts the next to-do, and Return on an empty one ends the list. ⇧⌘Return turns lines into to-dos and back. To tidy a list, right-click in the note and choose Format ▸ Move Done to Bottom, or Delete Done. The file stays plain Markdown (`- [x]` when done).
- **Styles.** The title, `# headings`, `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `==highlight==`, `> quotes` and code blocks (between two lines of three backticks) show as you type. They're only on screen: the file stays plain text.
- **Lists.** Return after `- item` or `1. item` starts the next one. Tab and ⇧Tab move list lines in and out.
- **A note in its own window.** Right-click a note and choose Open in Its Own Window: it floats above other windows, like a sticky note, until you close it. Click its pin to make it an ordinary window: other windows can cover it, and it stays on one desktop instead of showing on all of them. Clicking it, or choosing the note in the panel, brings it back to the front, on the desktop you're on.
- **More on right-click:** Open With another app, Show in Finder, Copy, Duplicate.
- **A cat for company.** Turn on "Show a cat by your notes" in Settings ▸ Notes, pick its coat (gray tabby, ginger, calico, tuxedo, black or white) and give it a name, and it lies on the Notes header. Its eyes follow your pointer and your typing. It hops into a little box when you make a note, pats a ticked to-do (and purrs when they're all done), sits up proud when you pin a note, swats one you move to the Trash and listens while Seashell reads aloud. On the shelves, it nods at what you drop in, waves at what you drag out, watches a file you drag over the panel and pounces as it passes, and puffs up when a big batch arrives. Click it to pet it, and keep petting for some kneading. Run the pointer along its back and it purrs in your trackpad (with "Force Click and haptic feedback" on in System Settings ▸ Trackpad). Press and hold on the empty space to its left for a red dot to chase. Left alone, it grooms or plays with a pencil, then rests its chin on its paws and dozes off with its tail tucked round, waking with a yawn and a stretch. It wears a Santa hat in December and keeps a pumpkin in October. With Reduce Motion on it keeps its faces but stays still.

## Where your things live

```
~/Documents/Seashell/
├── Stash/
│   ├── Main/          ← one folder per shelf
│   │   └── Beach day/ ← a stack is a folder on its shelf
│   └── Work/
└── Notes/             ← one Markdown file per note
```

They're plain files and folders. Changes you make in Finder, or on another Mac, show up in Seashell as they happen. Syncing between Macs needs iCloud Drive's **Desktop & Documents Folders** turned on. Keep Seashell up to date on all of them: 0.1.11 and older don't know about note colors, and clear them when they change the notes list.

To keep them somewhere else, such as another disk or a folder that another service syncs, open Settings and click Choose… next to Folder. Seashell moves its folder there and restarts. iCloud only syncs it in Documents or iCloud Drive; moving it out takes it off your other Macs, and Seashell warns you first.

## Settings

Open Settings from the menu bar icon, with ⌘, in the panel, or by clicking the Seashell icon on the panel's edge. It has four pages: General, Opening, Shelves and Notes.

- Theme: System, Light or Dark
- Text size, also ⌘+ / ⌘− / ⌘0 in the panel
- Open Seashell when you log in
- Folder: where your shelves and notes live, Documents unless you choose another
- Ask before stashing: over 500 MB, 1 GB, 5 GB, or never
- Dropping several: keep them together in a stack, or not
- Shake sensitivity: Off, Gentle, Normal or Firm
- Apps where shakes are ignored, such as drawing apps and games
- Pull down at the top edge to open the panel
- Keyboard shortcut
- New note shortcut
- Show a cat by your notes (off unless you turn it on), and its coat and name
- Play sounds

The menu bar icon's menu also lists your shelves, with how many items each holds, and how many notes you have. Choosing a shelf, or All Notes, opens the panel there, and Show in Finder opens Seashell's folder. Tips… shows the welcome tips again. About Seashell shows the version and has a Check for Updates… button, which asks GitHub for the newest release and offers its download page if it's newer.

## Privacy and resources

- No accounts, analytics or tracking. Seashell goes online only to fetch a picture you dragged from a web page (when the browser didn't hand over the file itself), and to ask GitHub for the newest version when you choose Check for Updates.
- It needs no Accessibility or Input Monitoring permission.
- It stays out of the way: no CPU use while idle and about 17 MB of memory at launch. It ignores ordinary pointer movement, watching only drags, scrolls (for pulling down) and the pointer while ⌥ is held.

## Building from source

You need Xcode, or just the Command Line Tools, with the macOS 26 SDK or later. There's no Xcode project: it's a Swift package.

Clone the repository:

```bash
git clone https://github.com/codexjdub/Seashell.git
```

Then build it, install it to `/Applications` and open it:

```bash
cd Seashell && scripts/run.sh
```

It signs the app ad hoc, which works but can make macOS treat each rebuild as a new app when it comes to permissions. To keep one identity across rebuilds, make a certificate of your own: open Keychain Access (search for it in Spotlight), choose Keychain Access ▸ Certificate Assistant ▸ Create a Certificate, and set the type to Code Signing. Then build with its name:

```bash
SIGN_IDENTITY="Your Certificate" scripts/run.sh
```

Other scripts:

```bash
scripts/test.sh
```

```bash
scripts/make-icon.sh
```

```bash
scripts/release.sh
```

```bash
scripts/clean.sh
```

`test.sh` runs the unit tests, `make-icon.sh` rebuilds the app icon from `Resources/AppIcon.svg`, `release.sh` builds the zip for a GitHub release (it needs a signing certificate, not ad hoc), and `clean.sh` deletes the build output. The version is set in `scripts/bundle.sh`. Build output goes to `~/Library/Caches/Seashell`, outside iCloud; nothing else cleans it up, so run `clean.sh` to free the space. Seashell writes a readable log to `~/Library/Logs/Seashell/Seashell.log`, trimmed at launch once it passes 1 MB.

## Uninstalling

1. In Settings, turn off Open Seashell when you log in.
2. Quit Seashell from its menu bar icon.
3. Delete `/Applications/Seashell.app`.

Your shelves and notes stay in Seashell's folder (`~/Documents/Seashell`, unless you chose another). To clear Seashell's preferences as well:

```bash
defaults delete io.github.codexjdub.seashell
```

## Acknowledgements

Inspired by Unclutter, Dropover, Yoink and OpenYoink. The icon borrows Zephyr's breath from Botticelli's *The Birth of Venus*.

## License

MIT. See [LICENSE](LICENSE).
