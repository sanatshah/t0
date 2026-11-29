# t0

A two-deck mixer for one iPhone. Deck A and deck B play into the same output: the speaker, the wired headphones, or the Bluetooth device iOS is already using. There is no headphone cue and no split output.

It is meant to be sideloaded from Xcode with a free Apple ID. It does not use the App Store, and it does not use any capability that needs a paid developer account.

## Put it on your iPhone

You need a Mac with Xcode 15 or newer (the version from the Mac App Store is fine), an iPhone on iOS 17 or newer, a USB cable, and the Apple ID you already use for the App Store. You do not need to pay for the Apple Developer Program.

1. Install Xcode and open it once so it can finish installing its extra components.
2. Plug the iPhone into the Mac. Unlock the phone. If it asks you to Trust This Computer, tap Trust and enter the passcode.
3. On the phone, turn on Developer Mode: **Settings → Privacy & Security → Developer Mode**. If that row is missing, it shows up after Xcode tries to install an app for the first time. Turn it on, let the phone restart, and confirm the prompt after it boots.
4. On the Mac, double-click `DeckMix.xcodeproj` at the top of this folder.
5. In Xcode, open **Settings → Accounts** (older Xcode calls it Preferences) and sign in with your Apple ID. A **Personal Team** appears under that account.
6. Click the blue **DeckMix** project in the left sidebar, select the **DeckMix** target, and open **Signing & Capabilities**.
   - Check **Automatically manage signing**.
   - Set **Team** to your Personal Team.
   - Leave the bundle identifier as `personal.sunny.deckmix`. If Xcode says it is already registered or cannot create the App ID, change it to something unique, such as `personal.sunny.deckmix.yourname`.
   - Do not add capabilities. Push, iCloud, App Groups, and Associated Domains need a paid account, and this app does not use them. Background audio is already declared in `App/Info.plist` and does not need a capability.
7. At the top of the Xcode window, set the run destination to your iPhone. Do not leave it on a simulator if you want to hear a real route and lock the screen.
8. Press the Run button, or Command-R.
9. The first launch usually fails until the phone trusts your signing certificate. On the iPhone open **Settings → General → VPN & Device Management** (on some versions the row is just **Device Management**). Under Developer App, tap your Apple ID, then Trust.
10. Press Run in Xcode again. t0 should open. The home screen name is t0. The Xcode project and target stay named DeckMix, and the bundle identifier stays `personal.sunny.deckmix`.

A free Personal Team profile lasts about 7 days. When the icon no longer opens, plug the phone back in, open this project, and press Run again. You do not need to change any code. Apple’s free accounts can only hold a few apps at a time; if signing fails with a message about too many App IDs, delete an old sideloaded app from the phone and try again.

## How to use it

The screens use a light paper layout: warm off-white, cream cards, charcoal type, and one burnt-orange accent. The phone is kept in light appearance.

Swipe sideways between three pages, or tap **Mix**, **A**, and **B** at the top. Three dots at the bottom mark the page. Mix is the page that opens.

**A and B.** Each deck has its own page. Tap **Load into A** (or B) and choose an mp3, m4a, wav, or aiff from Files. The app copies it to a 44.1 kHz file in t0’s Documents folder (about 20 MB per minute) and looks for a tempo in the first 90 seconds. Then use **Play**, drag the waveform to scrub, **Set cue** to remember a point, and **Cue** to jump back there and pause. **Sync** matches this deck to the other one. **4 / 8 / 16** is the beat loop; tap the same number again to turn it off.

If the BPM looks wrong, or it says no grid, use **−1 / −.1 / +.1 / +1** or **Tap**. **Beat grid** slides the downbeat by one beat or by 10 ms so the loop lines up with the kick. Nudging the BPM does not change the playback speed. It only moves the grid the loops snap to. After a sync, this page still shows that grid tempo, and a smaller line shows the tempo you hear.

**Mix.** Two channel strips. Each one shows a small tempo, then **Hi**, **Mid**, and **Low** knobs, then a volume fader. Drag a knob up or down. Double-tap it to put that band back to flat. Under the strips are the crossfader and a small master volume. The crossfader is equal-power, so the middle is not a hole. Let go near the center and it settles there. Ticks on a waveform are the beat grid. A dashed line is the cue. A light orange band is the loop.

Audio keeps going when the screen locks or you leave the app, as long as a deck is actually playing. The silent switch does not mute it. Pause both decks and iOS is free to suspend the app. A phone call, or unplugging headphones, pauses playback.

## Tests

The tempo detector, beat grid, loop lengths, waveform peaks, crossfader curve, tap tempo, tempo sync, EQ knob mapping, and the sample schedule live in `Packages/DeckMixCore`. They do not use AVFoundation, so they run without a phone:

```bash
cd Packages/DeckMixCore
swift test
```

On a Mac, use the `swift` that comes with Xcode (`xcode-select` pointed at Xcode). The app itself is the Xcode target and only builds on macOS with the iOS SDK.

## What v1 does

- Two `AVAudioPlayerNode` decks. Each one goes through an `AVAudioUnitTimePitch`, then a three-band `AVAudioUnitEQ` (low shelf at 100 Hz, parametric mid at 1 kHz, high shelf at 8 kHz), then that deck's fader. The faders sum into one mixer and the main output. iOS picks the route.
- Load one file per deck from Files (mp3, m4a, wav, aiff), with the security-scoped URL held only while the file is read and converted.
- Play, pause, and scrub.
- Offline BPM and first-downbeat detection on load. Manual BPM nudge, tap tempo, and grid nudge when detection is off.
- Loops of 4, 8, or 16 beats. The loop starts on the beat the playhead is already in, the length is a whole number of samples, and the player repeats one buffer with `AVAudioPlayerNode`’s loop option so the wrap is not driven by a timer.
- Overview waveforms from min/max peaks computed while the file is read, with a playhead, the loop, the cue, and beat ticks.
- Per-deck three-band EQ, from about −26 dB to +6 dB, with flat in the middle of the knob. Volume fader, equal-power crossfader, master volume. The EQ is before the fader.
- Per-deck sync. `AVAudioUnitTimePitch` changes the tempo and leaves the pitch where it is. The rate matches the other deck's effective tempo, or the nearest half or double when that sits closer to the original speed, and only within ±16%. The playhead then moves to the nearest beat so downbeats land together. Loops stay a whole number of beats on the source grid, so they are still 4, 8, or 16 beats at the new speed.
- Playback audio session so sound continues with the screen locked and in the background. Headphone unplug and audio interruptions pause the decks. Bluetooth play/pause pauses or resumes whatever was playing.

## Known limitations

- No headphone cue, no split output, and no separate cue mix. That was left out on purpose.
- No effects beyond the three-band EQ. Sync will stretch the tempo by at most 16% and keeps the original pitch. Farther than that, or when the other deck has no tempo, it does not change the rate. Half time and double time count as a match, so 62 against 124 does not double the file. Sync seeks that deck, so there is a short gap, the same as a scrub. The stretch sits after the loop buffer, so a loop seam can be a few milliseconds softer than with the rate at 1. Nudging the BPM still does not change playback speed. It only moves the beat grid.
- Beat detection listens to the first 90 seconds, prefers a kick-like pulse between 70 and 175 BPM, and can miss half-time, sparse, or ambient tracks. Tap a tempo and nudge the grid when the ticks do not sit on the kicks.
- Turning a loop on, or scrubbing, stops and reschedules that deck, so there is a short gap. Once the loop buffer is playing, the repeat itself is sample-accurate.
- Scrubbing outside an active loop clears the loop.
- One cue point per deck. Cue jumps there and pauses.
- Tracks longer than 30 minutes are refused. Each loaded track is stored as 32-bit stereo 44.1 kHz CAF under t0 in the Files app, roughly 20 MB per minute. Deleting that file out from under a loaded deck will break playback until you load it again.
- The lock screen shows a single title line, not two full decks. The play/pause button on a headset or speaker pauses or resumes both decks that were running.
- A free Apple ID build expires after about 7 days and has to be run from Xcode again.

## What to try on the phone first

This copy was checked with `swift test` on Linux. Xcode and the iOS SDK are not available here, so the app target, `AVAudioEngine`, the file picker, and background audio were not compiled or heard. On the phone, in this order:

1. Install, trust the developer certificate, and confirm t0 opens. The icon is a charcoal record on paper.
2. On page A, load one song and play it through the phone speaker.
3. On page B, load a second song. On Mix, move both volumes, the crossfader, and the master. Both songs should come out of the same speaker. Turn Low down on A and confirm the bass drops. Double-tap that knob and confirm the bass comes back.
4. If you have them, repeat on a Bluetooth speaker and on wired headphones.
5. With a deck playing, lock the screen for a minute and confirm the music continues. Unlock and confirm the playhead caught up.
6. Turn on a 4-beat, 8-beat, and 16-beat loop. Listen for a click at the seam and for the loop landing on the beat. If it is early or late, nudge the grid by 10 ms, or by a whole beat, and turn the loop on again.
7. If the BPM is wrong or missing, tap a tempo and turn the loop on again.
8. Scrub the waveform, set a cue, jump back to it, and confirm cue pauses.
9. Switch away to another app and come back.
10. Unplug headphones, or take a call, and confirm the mix pauses instead of jumping to the phone speaker at full level.
11. With both decks playing and a tempo on each, tap **Sync** on one deck. Its BPM should meet the other deck, or sit at half or double if one grid was counted that way, and the kicks should land together. A loop turned on afterward should still close on the beat. Two tempos more than about 16% apart should leave the speed alone and flash **Too far**.

## Regenerating the Xcode project

`project.yml` is the source for the project. `DeckMix.xcodeproj` is already generated, so you can ignore this unless you add or rename files.

```bash
brew install xcodegen
xcodegen generate
```

Run that from the folder that contains `project.yml`.
