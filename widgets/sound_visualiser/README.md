# Sound visualiser

The sound in the room, drawn live from the panel's microphones. Touch the
tile for the whole screen; there, swipe or use the arrows to go through the
styles, and the tile stays on the one you leave it on until the panel
restarts.

**Styles:** spectrum bars, mirrored bars, hi-fi lamps, VU meters,
oscilloscope, ring, waterfall, ridges, aurora, liquid, fireworks, star warp,
tunnel, kaleidoscope, and the Talktech logo three ways: dancing, as an
equaliser, and its mark pulsing. It can change style by itself every so often.

**VU meters:** one dial for the whole room, two for left and right, or three
to eight sharing the sound out from bass to treble. Each can have a peak
needle and a peak lamp, held for as long as you say; the face is cream,
black, blue glass or the theme's; the needle is a real one's third of a
second, or quick. 0 VU is set by itself, from how loud the room has been.

**What it hears with:** every microphone, the default one, or one you name.
Several are listened to separately and the best of each is drawn. Left and
right need a stereo microphone; without one, two microphones that
both hear the room have a dial each, and failing that both dials show the same. "Every microphone" leaves out
Bluetooth ones, as opening those turns the music playing over them to
telephone quality.

**What it does with it:** works out a few dozen numbers, draws them, and
forgets them. Nothing is recorded, kept or sent. The microphones are open only
while the picture is on screen, and voice control carries on hearing at the
same time.

It learns how loud the room's own fans and hiss are and leaves them out, and
stops drawing when it is quiet. It needs PipeWire's `pw-record` and `pw-dump`,
which voice control uses too: that is what its `process` permission is for.
