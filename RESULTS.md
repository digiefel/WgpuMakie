# Results, 2 January 2027

MacBook Pro M1 Pro, macOS 27.0, Safari 27.0, screen of 120 Hz, window 1512 x 860 at 2 pixels. "Online" is the website with WgpuMakie 5bed8c6, "new" the same with the branch shrink-web-viewer (dede6c2). Late: a frame that came more than 12.5 ms after the last one.
Safari's engine on mains power. Chrome on battery while the Mac was in use, so don't compare Chrome with Safari. The complete rows are in the thread "Review WgpuMakie #182 and #184" only.

| part | Safari's engine, limit off: online | new | Chrome: online | new |
|---|---|---|---|---|
| first visit, scroll down without a rest: longest stop | 1050 ms | 2156 ms | 74 ms | 125 ms |
| everything compiled, scroll up and down: late frames of about 6,120 | 15 | 23 | 124 | 34 |
| the same: longest stop | 50 ms | 55 ms | 46 ms | 51 ms |
| drag the 10M line, 65 / 75 / 84 % of its section: FPS of the line | 40 / 40 / 65 | 120 / 120 / 120 | 45 / 47 / 73 | 119 / 120 / 120 |
| drag any other figure of the home page: FPS | 119 to 120 | 117 to 120 | 118 to 120 | 118 to 120 |
| pointer over the blob, 400,000 / 1M markers: FPS | 121 / 116 | 121 / 120 | 121 / 118 | 121 / 116 |
| wind tunnel, 100,000 / 1M / 4M points: FPS | 120 / 70 / 30 | 121 / 108 / 33 | 120 / 99 / 36 | 120 / 120 / 39 |
| animated particles, all sliders but the first: FPS | 120 | 120 | 120 | 120 |
| animated particles, first slider at its maximum: FPS | 90 | 87 | 90 | 94 |
| surface and meshes: FPS | 120 | 120 | 120 | 120 |
| composite figures, each step: late frames, longest stop | 31, 200 ms | 39, 190 ms | 13, 291 ms | 14, 287 ms |
| how WgpuMakie draws plots, 242 s: mean FPS, late frames, longest stop | 84, 1661, 1484 ms | not measured | not measured | not measured |

With Safari's own limit on, as every visitor has it: 60 FPS in every part of the home page.
