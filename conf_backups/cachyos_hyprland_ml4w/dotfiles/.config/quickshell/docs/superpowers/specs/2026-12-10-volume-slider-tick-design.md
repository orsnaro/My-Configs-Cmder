# Volume slider tick — short design

**Status:** approved (approach A) 2026-12-10 **Scope:**
`StatusbarApp/VolumePanel.qml` (one file) + two contract lines in
`StatusbarApp/tests/volume_panel.sh`.

## Intent

Dragging the master volume slider in the volume dropdown gives no audible
feedback, so picking a level is guesswork. Add a brief tick on each change so
the new level can be judged by ear, like most volume sliders.

## Why it is this small

One panel file is shared by the center bar and both slim side bars
(`StatusbarWindow.qml`, `SlimBarWindow.qml`), so one edit covers all three
monitors. The pill's wheel/arrow path (`VolumeModule.qml`) is out of scope.

## Approaches considered

|                | How                                                                                                                            | Trade-off                                                                                                              |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------- |
| **A (picked)** | `Quickshell.execDetached(["pw-play", <freedesktop audio-volume-change.oga>])` on slider move, throttled to one spawn per 80 ms | Plays at the _new_ sink level, pipewire only, ~12 lines                                                                |
| B              | `canberra-gtk-play -i audio-volume-change`                                                                                     | Honors desktop sound theme, but libcanberra volume/mute is independent of pipewire: the tick could lie about the level |
| C              | Generated tone whose pitch tracks the level                                                                                    | Best feedback, needs temp WAV + more code; against "minimal"                                                           |

## Design (A)

- `panel.tick()` plays
  `/usr/share/sounds/freedesktop/stereo/audio-volume-change.oga` with `pw-play`
  (already used pattern: `execDetached`, see `VolumeModule.activate()`).
- An 80 ms single-shot `Timer` is a cooldown: a drag fires `onMoved` per pixel,
  the timer caps playback at ~12 ticks/s so the sound reads as a sweep instead
  of a machine gun.
- Hook: master slider `onMoved` → `panel.setVolume(value); panel.tick()`.
- Per-app sliders and the pill stay untouched.

## Non-goals

- No tick at 0 %/muted (a muted sink plays nothing anyway, so nothing to add).
- No new package, no config key, no per-output tick while switching outputs.
- No change to slider visuals, hover/hide behavior, or layout.

## Verification

- `bash StatusbarApp/tests/volume_panel.sh` (has one pre-existing failing check,
  see plan run) plus targeted greps for the two new contract lines.
- Manual: drag the slider; a tick per ~80 ms at the new level.
