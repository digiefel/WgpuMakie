# Late frames of the wind tunnel

The wind tunnel (`examples/11_fluid.jl`) at commit dede6c2 on a MacBook Pro with an M1 Pro, at 120 Hz. The picture is 2388 x 1582 pixels.

`missing.txt` counts the frames that the window didn't show in 30 s, by the library's own counter, with nothing else measuring.

`circles.txt` and `fastpixel.txt` come from 10 s recordings with Metal System Trace, each with 1 million markers: ordinary circles of size 1, and `FastPixel()`. They have one line for each frame that came 12 ms or more after the one before. All times are in ms, and 0 is when the frame before got its texture:

- `ask`, `got`: our thread asks macOS for a texture to draw into, and gets it.
- `in`: our thread hands the drawing over to the graphics card.
- `begin`, `end`: the card works on it.
- `show`: the picture is on the screen.
- `ours`, `server`: how long the card worked for us, and for the window server of macOS.
- `clock`: how much of the gap the card spent at each clock speed, in percent.

Two causes:

- With 1 million circles, the card has 8.9 ms of work for each frame. A refresh takes 8.3 ms, so it skips one every 7 to 8 frames.
- With `FastPixel()`, the card has 6.1 ms of work and finishes in time. macOS still hands over some textures a refresh late. The recording doesn't show why.

In a few lines the times of two frames are mixed up, because the recording doesn't say which picture belongs to which frame.

`late.py` and `read.py` make the tables from the XML that `xctrace export` writes.
