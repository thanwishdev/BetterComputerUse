# BCU - BetterComputerUse

**Lets Claude use your Mac in the background while you keep working.**

Claude can open web pages and Mac apps, click, type and check the result. It works behind your windows and leaves your mouse alone.

![The same job done by BCU in 46 seconds and by built-in computer use in 122 seconds](docs/race.gif)

*The same job, one run each, played at 5x speed. Across five jobs, BCU was 1.7x faster and used 43% less.*

## What it is for
Jobs where Claude has to see the screen. For example:

- "Open the page you just built, sign up, and show me phone and desktop."
- "Press every button in the app and tell me what is broken."
- "Rename these files in Finder and check that it worked."

## Two ways to work
**In the background.** This is the default. Nothing shows up on your screen.

**On screen.** Say "show me while you do it" and the window comes to the front. Buttons light up as Claude presses them, text appears letter by letter, and a small panel below says what it is doing. Your mouse still stays put.

## BCU vs built-in computer use
Five everyday jobs, three runs each with the same instructions. Both tools got every run right. Times and usage are medians. Usage is what the tokens cost at API prices for Claude Opus 5.6. On a Claude plan it counts toward your limits instead.

| Job | BCU | Built-in | Faster | Usage, BCU | Usage, built-in |
|---|---|---|---|---|---|
| **Finder:** new folder, rename, move, undo | **63 s** | 128 s | 2.0x | **$0.40** | $1.04 |
| **Preview, TextEdit and Finder** in one job | **55 s** | 104 s | 1.9x | **$0.48** | $0.99 |
| **TextEdit:** edit two of three open files, save | **42 s** | 58 s | 1.4x | **$0.38** | $0.52 |
| **Preview:** read tiny codes on three PDF pages | **32 s** | 41 s | 1.3x | **$0.38** | $0.48 |
| **System Settings:** read three values | **21 s** | 27 s | 1.3x | **$0.28** | $0.38 |
| **All five** | **212 s** | 358 s | **1.7x** | **$1.92** | $3.41 |

All five jobs added up:

| | BCU | Built-in |
|---|---|---|
| Claude thinking and writing | **172 s** | 314 s |
| Waiting for the tool | **39 s** | 45 s |
| Total tokens | **2.4 million** | 6.1 million |
| Tool calls | **48** | 137 |
| Back-and-forth rounds | **40** | 79 |
| Screenshots Claude looked at | **58** | 81 |
| Characters of text sent back to Claude | **24,000** | 109,000 |
| Calls that had to be retried, all 15 runs (every job still ended right) | 9 | **0** |

BCU only sends back what changed, so Claude has less to read and needs fewer rounds. That saves both time and usage.

## What each one can do
| | BCU | Built-in |
|---|---|---|
| Use apps behind other windows | Yes | Yes |
| Several steps in one call | Yes | Yes |
| Click and type in web pages | Yes, in its own Chrome | No, it can only look (Claude in Chrome does that) |
| Catch things that flash by | Yes | No |
| Tell you when a click did nothing | Yes | Sometimes |
| Highlight each step so you can follow along | Yes | No |
| Work in several Claude sessions at once | Yes | No, one at a time |
| Needs to take over your screen and mouse | Never | For some jobs, after asking |
| Ask before using an app | No, but password apps are blocked | Yes, every app |
| Setup | Install it, allow two permissions | Built in: turn it on, allow two permissions |
| macOS | 27 or later | 14 or later, 15 to work in the background |

All runs and how they were measured: [docs/results.md](docs/results.md)

## Install
You need macOS 27, Xcode with Swift 6, Claude Code, and Google Chrome for web pages.

```
git clone https://github.com/thanwishdev/BetterComputerUse
cd BetterComputerUse
scripts/install.sh
```

Then allow two things in System Settings > Privacy & Security. Web pages work without them.

1. **System & App Protection Override** (on macOS 27.0 to 27.2: Device Control and Data Access). If BetterComputerUse is not in the list, click **+** and add it from the Applications folder in your home folder. Choose **Override System Protections**, not Choose Apps. This lets BCU control your Mac.
2. **Screen & System Audio Recording.** Turn on BetterComputerUse.

Open a new Claude Code session and you are done.

To uninstall: `scripts/install.sh --remove`

## Good to know
- Claude really does click and type in your apps, so be careful what you ask for. Password fields, password apps and the Privacy & Security pages in System Settings are blocked.
- Screenshots go to Claude and nowhere else.
- Background clicks don't work in Minecraft. Use built-in computer use for games like that. Full-screen apps are barely tested.
- There is one browser per Claude session, so subagents have to take turns.
- Protected films go black while Claude is watching a window.
- You may see a small grey box flash under a text field. That is macOS AutoFill looking for a one-time code. In your own app, set `NSAutoFillRequiresTextContentTypeForOneTimeCodeOnMac` to `true` in Info.plist to stop it.

## For developers
The core is in `Sources/BCUKit` and the MCP server in `Sources/bcu`. To run the tests: `swift build -c release && Tests/run_all.sh`

Not affiliated with Anthropic. [MIT license](LICENSE).
