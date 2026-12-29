# Test results

Tested on 28 December 2026 on one Mac (M5 Pro, macOS 27) with Claude Opus 5.6.

## BCU vs built-in computer use
Five everyday jobs, three runs per tool. Every run used a new Claude session and the same instructions, and the result was checked in the files and apps afterwards. Both tools got all 15 runs right.

| Job | BCU, all three runs | Built-in, all three runs | Faster (median) |
|---|---|---|---|
| Finder: new folder, rename, move, undo | 42, 63, 68 s | 88, 128, 142 s | 2.0x |
| Preview, TextEdit and Finder in one job | 50, 55, 91 s | 96, 104, 114 s | 1.9x |
| TextEdit: edit two of three open files, save | 32, 42, 53 s | 46, 58, 65 s | 1.4x |
| Preview: read tiny codes on three PDF pages | 32, 32, 34 s | 41, 41, 45 s | 1.3x |
| System Settings: read three values | 19, 21, 52 s | 20, 27, 61 s | 1.3x |
| **Medians added up** | **212 s** | **358 s** | **1.7x** |

All 15 runs added up:

| | BCU | Built-in |
|---|---|---|
| Time | 685 s | 1,076 s |
| Tool calls | 140 | 407 |
| Screenshots | 170 | 250 |
| Tokens written by Claude | 38,869 | 82,523 |
| Tokens written to cache | 747,839 | 1,053,410 |
| Tokens read from cache | 6,340,023 | 17,391,344 |
| Cost at API prices | $5.79 | $10.40 |
| Calls that returned an error | 9 | 0 |

- Cost uses Claude Opus 5.6 prices per million tokens: $20 output, $4 input, $5 cache write, $0.20 cache read.
- The nine errors were windows BCU could not find or see. Claude tried another way each time.
- Two more jobs, in Roblox Studio, are not listed. BCU was faster in both.

## The clip in the readme
The clip shows "Preview, TextEdit and Finder in one job", filmed a day later with one run each: 46 s for BCU and 122 s for built-in. The gap is wider than in the table above, where the same job took 55 s and 104 s. An earlier built-in take of 82 s was not used because the folder was not renamed.

## Checking work by eye
A separate Claude session made 16 web pages, Mac windows, 3D scenes and animations, and hid visible faults in 11 of them. BCU was used to find the faults.

| | Result |
|---|---|
| Hidden faults found | 22 of 22 |
| False alarms | 0 |

Built-in computer use was not part of this test.

## Tricky situations
80 runs with traps, such as a list that moves, two windows with the same name or a save that fails. BCU got 79 right, after mistakes of the automatic grader were corrected by hand. The one failure is fixed.

## Automatic tests
All 237 checks pass.

## Limits
- The jobs were picked by the author of BCU, and the samples are small.
- The comparisons ran on a slightly older build than the published one.
- Everything was measured in the background. Highlighting each step on screen is slower: 1.6 s instead of 1.2 s for a four-step form.
- Full-screen apps, most games and jobs of many minutes were not tested.

The jobs and scripts are in `Tests/race`.
