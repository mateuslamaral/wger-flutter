# Step 5: the follower next to gym mode (consistency pass)

At bdde6b52 (freya-link/step5-c-v2, PR #40).

For each screen, gym mode (left) next to the follower, the screen shown when the watch leads (right), in PT and EN. Both use the
phone's dark Freya theme at 390×844, and the last two pairs use a small iPhone (320×568) at 200% text. Both sides show the same
workout: the test routine's first day, bench press 3 × 100 kg with RiR 1,5, and the same past sets. The follower's rest timer runs on
the real clock while its picture is taken, so it can read a few seconds less than gym mode's.

- `pairs_pt.png`, `pairs_en.png`: set, rest, rest over, menu, ending, after the last set, small iPhone 200% set and rest.
- `watch_only_pt.png`, `watch_only_en.png`: states that only exist with the watch (out of reach, set not logged, end with sets
  left, ended with a set not logged, paused on the watch). In "ended", the follower has closed: the black is the test's empty page
  under the toast.
- `normal/`, `follower/`: the single pictures.
- At 200% text the clock in the top bar is smaller next to the watch icon: that is the shared bar, the same in gym mode while the
  link is on.

What still differs on purpose:

- No target card or plan-changed sign: both are built from sets logged on the phone; here the watch logs.
- Plates and "Última vez" show only while the watch shows the plan's exercise (after a swap there they would be another's).
- No page arrows or swipe: the watch picks the set, and the phone can't move it.
- Menu: pause (the watch pauses its HealthKit workout) and "End workout"; no exercise list, swap or add, because the link has no
  commands for them.
- Ending and after the last set: gym mode goes to its end page (notes, impression), which the phone writes. With the watch, the watch
  saves and ends the workout.
