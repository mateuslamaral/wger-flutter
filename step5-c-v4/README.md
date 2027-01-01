# Step 5: the follower next to gym mode (consistency pass)

At 53035058 (freya-link/step5-c-v2, PR #40).

For each screen, gym mode (left) next to the follower, the screen shown when the watch leads (right), in PT and EN. Both use the
phone's dark Freya theme at 390×844, and the last two pairs use a small iPhone (320×568) at 200% text. Each side uses its own test
routine, so the exercise names and numbers differ.

- `pairs_pt.png`, `pairs_en.png`: set, rest, rest over, menu, ending, after the last set, small iPhone 200% set and rest.
- `watch_only_pt.png`, `watch_only_en.png`: states that only exist with the watch (out of reach, set not logged, end with sets
  left, ended with a set not logged, paused on the watch). In "ended", the follower has closed: the black is the test's empty page
  under the toast.
- `normal/`, `follower/`: the single pictures.

What still differs on purpose:

- No history row, plate calculator or target card: the watch's live state has no exercise id, and these read sets logged on the
  phone.
- No page arrows or swipe: the watch picks the set, and the phone can't move it.
- Menu: pause (the watch pauses its HealthKit workout) and "End workout"; no exercise list, swap or add, because the link has no
  commands for them.
- Ending and after the last set: gym mode goes to its end page (notes, impression), which the phone writes. With the watch, the watch
  saves and ends the workout.
