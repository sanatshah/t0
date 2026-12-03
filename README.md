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

Swipe sideways between five pages, or tap **Mix**, **Lib**, **A**, **B**, and **FX** at the top. Five dots at the bottom mark the page. Mix is the page that opens. **Lib** lists songs already copied into t0, with tempo and key when they were analyzed. It does not read the Apple Music library.

**A and B.** Each deck has its own page. Tap **Load into A** (or B) and choose an mp3, m4a, wav, or aiff from Files. The app copies it to a 44.1 kHz file in t0’s Documents folder (about 20 MB per minute) and looks for a tempo and the first beat. Then use **Play**, drag the waveform to scrub, and **4 / 8 / 16** for a beat loop (tap the same number again to turn it off). The BPM is read-only. **Master** marks the tempo reference. The first deck you play is the master, until you tap **Master** on the other one. If the master stops and the other deck is still playing, that deck takes over. The other deck stays locked to the master's tempo and beats on its own, including after a load, play, seek, or loop, and when **Master** moves. If the tempos are more than about 16% apart, after half time and double time, it leaves the speed alone and shows **Too far**. A deck with no beat grid plays at its original speed.

**Mix.** Two channel strips. Each one shows a small tempo and an orange dot while that deck is playing (it flashes on the beat), then **Hi**, **Mid**, and **Low** knobs, a **Filter** knob, a volume fader, and **FX1** through **FX4** sends. Double-tap the channel name to reset the EQ, filter, and sends. The volume stays. A thin stereo meter sits on the outer edge of each strip (left of A, right of B). It reads the channel after the EQ and filter and before the fader. Drag a knob up to boost and down to cut. Double-tap it to return to center, which is flat for the EQ and fully bypassed for the filter. The bottom of an EQ knob kills that band. The filter knob is always on: low-pass to the left, high-pass to the right, and silent at the center. Either send, or both, can be on. Turning a send off lets the repeats finish instead of cutting them. Under the strips are four return sliders, labeled with whatever effect is on that slot. The channel faders are the only level into the speakers. A light orange band on a deck's waveform is the loop.

**FX.** A card for each effect. Echo is a damped repeat and Delay is a clean one. Each card has the beat length (1/4, 1/2, 3/4, 1), feedback, and an **FX1**–**FX4** switch. Tap a slot to put the effect there, or tap it again to take it off. A slot holds one effect, so assigning one replaces whatever was there. Echo starts on FX1 and Delay on FX2. FX3 and FX4 start empty. The choice is remembered. Both follow the master deck's tempo, or 120 if that deck has no beat. Moving an effect dips that return for a moment so it does not click.

Audio keeps going when the screen locks or you leave the app, as long as a deck is actually playing. While something is playing, the lock screen and the Dynamic Island show the t0 mark, the track, and the master BPM. The lock screen player also uses that mark as its artwork. The silent switch does not mute it. Pause both decks and iOS is free to suspend the app. A phone call, or unplugging headphones, pauses playback.

## Tests

The tempo detector, beat-grid anchor, musical key, loop lengths, waveform peaks, channel levels, tap tempo, master/slave sync, EQ knob mapping, effect timing, effect assignment, meter levels, and the sample schedule live in `Packages/DeckMixCore`. They do not use AVFoundation, so they run without a phone:

```bash
cd Packages/DeckMixCore
swift test
```

On a Mac, use the `swift` that comes with Xcode (`xcode-select` pointed at Xcode). The app itself is the Xcode target and only builds on macOS with the iOS SDK.

## What v1 does

- Two `AVAudioPlayerNode` decks. Each one goes through an `AVAudioUnitTimePitch`, then a three-band `AVAudioUnitEQ` (low shelf at 250 Hz, wide parametric mid at 1 kHz, high shelf at 4.5 kHz), then a channel filter, then that deck's fader. The faders sum into one mixer and the main output. iOS picks the route.
- Load one file per deck from Files (mp3, m4a, wav, aiff), with the security-scoped URL held only while the file is read and converted.
- Play, pause, and scrub.
- Offline BPM and first-beat detection on load. The grid is set from that, with no manual nudge.
- Loops of 4, 8, or 16 beats. The loop starts on the beat the playhead is already in, the length is a whole number of samples, and the player repeats one buffer with `AVAudioPlayerNode`’s loop option so the wrap is not driven by a timer.
- Overview waveforms from min/max peaks computed while the file is read, with a playhead, the loop, and beat ticks.
- Per-deck three-band EQ. The middle of the knob is flat, the top is about +6 dB, and the bottom kills the band. A per-channel filter sits after the EQ and before the fader: center is bypassed, left is a resonant low-pass down to about 200 Hz, right is a resonant high-pass up to about 8 kHz. The channel fader is that deck's only level into the mix. The main output stays at unity.
- Pre-fader stereo level meters, one on the outside of each channel. A tap on the filter output measures RMS and peak; the bar attacks quickly and falls over about 300 ms, with a short peak hold. The top segments are the clip zone.
- Post-fader FX1 through FX4 sends. Each slot is an `AVAudioUnitDelay`. The FX page lists the effects (echo and delay today) and assigns each one to FX1, FX2, FX3, FX4, or none. A slot holds one effect. Beat length and feedback belong to the effect. Both follow the master tempo. The dry path stays up; the Mix sliders are the wet returns and are labeled with the effect on that slot. Sends are gates, so tails ring out. Assignments are stored in UserDefaults.
- A Library page of songs t0 has already copied, with title, artist when the file tags have one, duration, BPM, and key. Tap loads the quiet deck (A if both are playing or both are stopped). Hold the row to choose A or B. Analysis is stored in Application Support and reused for the same file.
- Musical key is a chroma profile matched to the Krumhansl–Schmuckler major and minor templates. The deck page and the library show it as Camelot plus a written name, for example `8A / A minor`.
- Master/slave sync is always on. The deck that is not master follows the master's tempo and beats, within ±16% after half time and double time. Farther than that, the rate stays put and the deck shows **Too far**. No grid means original speed. **Master** still chooses the reference. The lock re-aligns after a load, play, seek, or new loop. Pitch stays put.
- Playback audio session so sound continues with the screen locked and in the background. Headphone unplug and audio interruptions pause the decks. Bluetooth play/pause pauses or resumes whatever was playing.

## Known limitations

- No headphone cue, no split output, and no separate cue mix. That was left out on purpose.
- No effects beyond the EQ, the channel filter, and the four send slots. Each slot can be echo or delay, and that is the whole list. Sync will stretch the tempo by at most 16% and keeps the original pitch. Farther than that, or when the master has no tempo, it does not lock. Half time and double time count as a match, so 62 against 124 does not double the file. Locking or re-aligning seeks that deck, so there is a short gap, the same as a scrub. The stretch sits after the loop buffer, so a loop seam can be a few milliseconds softer than with the rate at 1. Beat detection can miss a track with no drums. There is no manual tempo edit when it does.
- Library only lists files t0 has already copied into its Documents folder. It does not see Apple Music, iCloud Drive, or the rest of Files. That would need a new permission. Title and artist come from the file's tags when AVFoundation can read them. BPM, the beat-grid anchor, confidence, and key are saved in Application Support and reused when the same file is picked again. Key is a major or minor estimate, not a Camelot guarantee.
- Beat detection listens to the first 90 seconds, prefers a kick-like pulse between 70 and 175 BPM, and can miss half-time, sparse, or ambient tracks. There is no manual grid edit when the ticks miss the kicks.
- Turning a loop on, or scrubbing, stops and reschedules that deck, so there is a short gap. Once the loop buffer is playing, the repeat itself is sample-accurate.
- Scrubbing outside an active loop clears the loop.
- No cue points.
- Tracks longer than 30 minutes are refused. Each loaded track is stored as 32-bit stereo 44.1 kHz CAF under t0 in the Files app, roughly 20 MB per minute. Deleting that file out from under a loaded deck will break playback until you load it again.
- The lock screen shows a single title line, not two full decks. The play/pause button on a headset or speaker pauses or resumes both decks that were running.
- A free Apple ID build expires after about 7 days and has to be run from Xcode again.

## What to try on the phone first

This copy was checked with `swift test` on Linux. Xcode and the iOS SDK are not available here, so the app target, `AVAudioEngine`, the file picker, and background audio were not compiled or heard. On the phone, in this order:

1. Install, trust the developer certificate, and confirm t0 opens. The icon is a lowercase t0 in LED segments on cream, with an orange slash through the zero. The same mark sits at the top left of the app.
2. On page A, load one song and play it through the phone speaker.
3. On page B, load a second song. On Mix, move both channel volumes. Both songs should come out of the same speaker, and either fader at the bottom should silence that deck. Turn Low down on A and confirm the bass drops. Double-tap that knob and confirm the bass comes back. Double-tap the channel name and confirm the EQ, filter, and sends reset while the volume stays. The meters on the outer edges of the strips should move with the music and ignore the channel fader. The return sliders are labeled Echo, Delay, FX3, and FX4.
4. On FX, put Delay on FX1. Echo should leave that slot, the Mix slider should say Delay, and the return should dip instead of clicking. Leave the app and come back. The assignment should still be there.
5. If you have them, repeat on a Bluetooth speaker and on wired headphones.
6. With a deck playing, lock the screen for a minute and confirm the music continues. Unlock and confirm the playhead caught up.
7. Turn on a 4-beat, 8-beat, and 16-beat loop. Listen for a click at the seam and for the loop landing on the beat the detector found.
8. On Mix, with a deck playing, confirm the orange dot on that strip flashes with the beat and disappears when you pause.
9. Scrub the waveform and confirm the playhead follows.
10. Switch away to another app and come back.
11. Unplug headphones, or take a call, and confirm the mix pauses instead of jumping to the phone speaker at full level.
12. With both decks playing, the one you started first shows **Master**. The other deck's BPM should meet it, or sit at half or double, and the kicks should land together. Seek or turn a loop on and confirm they still line up. Pause the master and confirm the playing deck takes **Master**. Two tempos more than about 16% apart should leave the speed alone and show **Too far**.
13. Open **Lib**. The two songs should be listed with duration, BPM, and key. Tap one while the other deck is playing and confirm it loads into the quiet deck. Hold a row to choose A or B. Load the same file again and confirm it does not sit on "analyzing" for the full detect.

## Regenerating the Xcode project

`project.yml` is the source for the project. `DeckMix.xcodeproj` is already generated, so you can ignore this unless you add or rename files.

```bash
brew install xcodegen
xcodegen generate
```

Run that from the folder that contains `project.yml`.
