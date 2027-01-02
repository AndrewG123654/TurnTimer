# Turn Timer
Shows the miles AND minutes left before your next turn, and learns how you drive. Phone screen, very easy, no CarPlay.
Started Dec 29 2026. Research and reasons: `~/reports/phone-agent-research-2026-12-29/FINAL.md`.

## What works
- `TurnTimerApp`: search a place, live Apple map with traffic, countdown, voice, new route when you leave the road, remembers how you drive. Runs on Andrew's iPhone. Nobody has driven with it yet.
- Countdown engine (`TurnCore`): handles tunnels, blurry GPS, red lights, wrong turns, U-turns and routes that pass the same spot twice. Shows "No GPS" and "Rerouting". Doesn't learn from parking, long stops or guessed times.
- Traffic: the turn you're heading to is re-timed every minute, the next few every 3 minutes. If traffic changes a lot mid-stretch, that stretch isn't used for learning.
- Voice: a few seconds after each turn, "Next turn in 6 minutes" (under 3 minutes it names the turn instead). Then a 2-minute warning, a 1-minute warning before freeway exits, "In 800 feet, turn right...", then "Turn right" at the turn. `turnsim voice` lists every line. Mute is next to End.
- That first line has its own switch, "Say time to next turn": on the route page and in the Sign menu. It starts on. It is the only thing our voice says while Google Maps, Waze or Apple Maps leads. Off, long quiet roads say "No turns for about 13 minutes" like before.
- Picking a route: up to 3 routes shown as signs, so the card counts to the same turns as the maps app. "Show the map in" opens the trip in Google Maps, Waze or Apple Maps. A copied link from any of them can be pasted in as the destination.
- Floating sign (picture in picture, `FloatWindow.swift`): works on a real iPhone over Google Maps and Apple Maps. iOS allows only the four corners or tucked off the side, and picks the width. Pinch resizes it.
- Sign sizes (`SignSize.swift`): Big (the whole sign), Small (turn arrow and time), Locked (the strip at the top of the phone, `LockScreen.swift`; covers nothing in the map, only on phones that have the strip). Made because every corner hid something in Apple Maps.
- Night colors after sunset (`Sun.swift`). Yellow edge when it's time to act. A "Maps" button goes back to the other maps app.
- Demo video: `demo/turn-timer-demo.mp4` (road sign look). The first version is `demo/turn-timer-demo-v1.mp4`.
- Ad: `ad/turn-timer-ad.mp4`, 22 s, our own 3D toy world. Change `ad/script.txt`, then `voice.py`, `sound.py`, `make.py film <folder> 0 700`, `join.sh <folder>`. Not posted anywhere.

## The design: a road sign (Andrew picked it Dec 31)
- Green highway sign, white border, the lettering style road signs use. Giant minutes, miles beside it, arrow and road name. A thin line under it says the turn after.
- Yellow means "now" and nothing else. Marks on the road ("2", "1") stand still like mile markers.
- When GPS drops, the number goes away. Never show a frozen time.
- Everything is in `TurnScreen.swift`; colors and lettering in `Look`. Don't use SwiftUI's `ViewThatFits` there: it looped forever and crashed.

## Accuracy (details: r27 in the research folder)
The countdown corrects itself with how this drive is really going, not only with Apple's time. On hard simulated drives it had never seen: average miss at 5 min went from 77 to 61 s, at 2 min 24 to 21 s, at 1 min 18 to 17 s, and "you have 20+ s more than you do" at 2 min went from 17% to 8%. Under a minute, what's left is mostly red-light luck. On Transit's public arrival-time benchmark (now the main score, printed by `turnsim hard`): 83% to 89%, and 86% to 90% on the other routes. All simulated: this proves the code, NOT real-road accuracy.

It also remembers roads: each block's usual time for you, so one slow light by your house counts (`Learner.places`, stays on the phone). Test with `turnsim commute 11 13`. On unseen repeat trips the average miss did NOT improve (17.8 to 17.6 s at 1 min). After 10 trips "20+ s too much" dropped from 9% to 7% at 1 min and 7% to 4% at 30 s. Small, simulated.

## App plus floating card (agreed Dec 31)
iPhones don't allow drawing over other apps, except a small floating video window, which speedometer apps already use over maps. We can't read Google's or Waze's route. In 12 test trips Apple matched Google's whole route on about 6, so the card can count to a different turn. The route picker is there to fix that by hand.
Who it's for and whether anyone pays: r29 in the research folder. Short version: no proof anyone would pay yet.

## Rules from the Dec 31 outside review (code 6/10, design 7.5/10 before these fixes)
- Never show a guessed time. Until Apple has timed the road, the sign shows miles and "Timing...".
- Under 3 minutes, count in halves and round down.
- If the other maps app goes another way twice in 5 minutes, say "Different route" instead of counting to the wrong turn.
- Straight past a turn: noticed in about 5 s (was 8).
- Open the other maps app only once the sign is really floating; if it can't float, say so.
- Trips end by themselves after arriving or parking. Learning is saved at every turn.
- `Phone` (Driving.swift) holds calls the lock screen widget isn't allowed to make.

## Long stops and waiting in line (Jan 1 2027, `turnsim stops 41 44`)
Two separate reviews found the same fault: after a long stop the time stayed doubled until the next turn. Now standing still past 90 s doesn't count as a slow road, and the number holds while you stand (only a new Apple time moves it). On seeds and routes not used for the idea, the miss in the 3 minutes after a blocked road went from about 110 s to about 30 s. Worse in one case: a crawl Apple never hears about (about 100 to 160 s), but that errs early, which is the safe way.
- The number only goes up for a change of at least 10 s and 12%. What you read jumps back up 2.6 times an hour instead of 11, with the same accuracy.
- Waiting in line for the turn shows "<1 min", not "5 sec": nobody can know a red light.
- Apple's other routes are kept during the trip. Drive onto one and the countdown changes to it at once.
- With Google Maps or Waze leading, leaving our route says "Follow Google Maps", never "Rerouting".
Made-up drives only. The outside review is in `~/reports/turn-timer-fable/REPORT.md`.

## How much accuracy is left (`turnsim limit`)
A helper that knows the exact traffic, every light's average wait and the driver's habit, but not the future, still misses by 16-18 s at 2 min and 13-14 s at 1 min. We're at 21-22 and 16-17. Asking Apple for traffic sooner when the pace suddenly changes was tried and made no difference. Real drives are the next step, not more tuning.

## Not done
1. On a real iPhone (Dec 31 2026): the floating sign works over the Home Screen and Apple Maps, keeps counting, survives a lock, and GPS, search, routes, mute and End work. Build 26ba01f is installed and rechecked: parked without "No GPS", two-tap End, bigger floating sign over Google Maps, Dynamic Island countdown, and no stray letter at the turns watched. Opening Google Maps from the app is refused while the phone is used through iPhone Mirroring (iOS log: app is "neither visible nor entitled", because the real screen is locked), so that one step must be tested in hand. Andrew did that Dec 31 and it works. Builds after it add Big, Small and Locked; those passed the robot trip but have not been on the phone. Only the phone can show Small's true size, pinching, and whether Locked keeps counting while moving. Also not confirmed: voice by ear, a real drive.
2. Real drives with a passenger holding the phone. Under 18, California bans drivers from using a phone even hands-free (Vehicle Code 23124).
3. A frontage road about 30 m from the freeway looks the same to GPS.
4. Before giving it to anyone: Apple's terms (r21, r22) need a "sole risk" notice and Apple's map on screen, and don't allow charging just for map access. Pick a new name too; other timers already use "Turn Timer". `routes/` holds Apple data for testing only.

## Robot trip (`gh workflow run trip.yml`)
A robot uses the app in a simulated iPhone and iPad: searches, picks Apple Maps, drives with pretend GPS, goes home, locks, comes back, misses a turn, ends. Passed Dec 31. It found two things, both fixed: the floating sign stayed on top of our own sign after coming back, and the old search hid the recent places.

The robot's second trip starts after its GPS script has ended, so that car is parked: the miles stay put and the minutes climb. That is the test, not a GPS bug.

## Cloud checks (`gh workflow run check.yml`)
Builds `turnsim` on GitHub and returns it with pictures of the signs. Use it when the Mac is low on memory.

## Real drives
Each drive is saved on the phone only (Files > On My iPhone > Turn Timer > Drives, newest 30). The start page says how far off the last one was, with a Share link. `turnsim replay <files>` runs them again and compares our timing with Apple's own. The files show where you drove, so never upload them.

## iPhone build
Project AndrewG123654/TurnTimer, public only while building (private builds hit GitHub's monthly limit). Make it private again when a round is done. `gh workflow run iphone.yml`, then `gh run download` gives an unsigned `TurnTimer.ipa`. Install it with a free Apple ID (lasts 7 days) or through a parent's $99/yr account.

## A pretend drive on the real iPhone (not tried yet)
`turnsim gpx 0 <file>` writes a made-up drive. `pymobiledevice3` can play it into the phone over the cable: rules in `~/.claude/github-tools.md`, ask Andrew before each one, always run its clear command after. iOS marks such positions as simulated, and the app then doesn't learn, log the drive or keep an unfinished trip.

## Run it
`swift build -c release`, then:
- `.build/release/turnsim check -v` from this folder, and again from `rush-hour/` (about 5 s each)
- `.build/release/turnsim commute 11 13`: the same trip day after day
- `.build/release/turnsim hard 11 13`: the hard drives (seeds 1-2 were used for tuning, so grade on others)
- `.build/release/turnsim stops 41 44`: dead stops partway, with and without Apple knowing
- `.build/release/turnsim fetch` (new Apple routes), `still <folder> <route> 2@170 3@15n start` (pictures of moments: turn number @ seconds left, n = night), `film` (video frames)
- `.build/release/TurnTimerApp --demo` (the app on the Mac)
Code: `TurnCore` counts, `TurnUI` is the screens, map and GPS, `TurnTimerApp` starts it, `turnsim` tests it.

## Real roads (Jan 2 2027, `turnsim roads`, `read`, `stress 1 4 show`, `times 0 7`)
`roads` saves 22 real Apple routes (tunnels, rotaries, hairpins, parkways) in `roads/`, which stays on this Mac. `stress` drives them all with good and bad GPS and then drives straight past every turn. What it led to:
- The trip ends at "Prepare to park your car". Apple adds the walk from the lot after it.
- East Coast and Texas freeways count as freeways, one road name per sign, "On your left" at the end, and spoken names for RT, IH, Expwy and the rest.
- GPS lost before a turn: the turn is still said once, going by the last speed.
- Hairpins: after lost GPS the way the car faces picks the right side.
- A stretch Apple times the long way around is asked again with one end moved 30 m.
- Every question to Apple has a time limit (8 to 12 s). Before, one that was never answered froze the search, and could have stopped rerouting for the rest of a drive. The robot caught it Jan 2. Search and the first route also try once more before showing an error.

Simulated, runs 1 to 4: 0 wrong turns, 0 wrong places, every missed turn noticed (5.5 s on average), and 10 of 1,392 turns with no warning, all with bad GPS.

## Reviews of Jan 1 2027
Three fresh reviews, about 30 findings. Fixed, each with a check where a check is possible:
- Arriving: turning in to park within 150 m of the end counts as arrived. If you then drive on, it takes it back.
- Leaving a lot or garage: "Drive to the route" instead of "Rerouting", and no number until it can move. Only at the start of a trip, never after a reroute.
- Roundabouts get a ring with the exit number. No arrowhead: Apple doesn't say which direction the exit points.
- "No GPS" after 5 s when rough GPS keeps coming (garage), 45 s when parked in silence. "Finding GPS" before the first fix.
- A new road is timed as soon as you turn onto it. A new route that starts behind you is asked for again from about 7 s down your road.
- With another maps app leading, our voice says only times. Nothing is said during a phone call. The sign's sound comes back after one.
- "Continue to ..." after the phone closes the app, or after a long stop. If your road isn't offered any more, you pick.
- Swiping the app away takes the lock screen countdown with it. Streets "toward I-405" no longer count as freeways.
Left for after a real ride: whether "off by about N sec" belongs on the start page, a spoken "slower ahead", fewer choices on the route page.
Only a real phone can show: a real call, swiping the app away, Locked, and the Maps button.
