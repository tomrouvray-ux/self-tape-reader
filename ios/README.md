# Self-Tape Reader for iPhone

This is the iPhone app version of Self-Tape Reader. It shows the same app as the website, but it uses Apple's own speech recognition, voices and camera. Safari doesn't give websites those, so the reader follows your lines far better here, even while you're filming.

It costs nothing. You put it on your own iPhone from your Mac with your normal Apple ID. Because it isn't from the App Store, Apple asks you to put it on again every 7 days. That takes about a minute, and nothing you've saved is lost.

## What you need

- A Mac with **Xcode** (free from the Mac App Store; it's a big download, so give it a while).
- Your iPhone on iOS 17 or later, and its cable.
- Your Apple ID.

## First time (about 15 minutes)

1. **Get the files.** On the GitHub page for this repository, click the green **Code** button, then **Download ZIP**. Open the zip. Inside, go to `ios` and find **SelfTapeReader.swiftpm**.
2. **Sign Xcode into your Apple ID.** Open Xcode. In the menu bar choose **Xcode → Settings → Accounts**, click **+**, choose **Apple ID** and sign in.
3. **Open the app.** Double-click **SelfTapeReader.swiftpm**. It opens in Xcode. Wait for the progress bar at the top to finish.
4. **Pick your team.** In the left-hand list, click **Self-Tape Reader** at the very top. Open the **Signing & Capabilities** tab and set **Team** to your name (it says *Personal Team*).
   - If Xcode says the bundle identifier is taken, change the last part of it to something only you would use, for example `com.yourname.selftapereader`.
5. **Plug in your iPhone.** Unlock it and tap **Trust** if it asks.
   - The first time, the iPhone needs **Developer Mode**: on the iPhone go to **Settings → Privacy & Security → Developer Mode**, turn it on and let it restart. (The option only appears after the iPhone has been plugged into Xcode once.)
6. **Choose the iPhone and run.** At the top of the Xcode window, click the device name and choose your iPhone. Press the **▶ Run** button (or Cmd-R).
7. **Trust yourself on the iPhone.** The first time, the iPhone says *Untrusted Developer*. Go to **Settings → General → VPN & Device Management**, tap your Apple ID and tap **Trust**. Open the app again.
8. Allow the microphone, speech recognition and camera when the app asks.

## Updating the iPhone app

When the iPhone part changes, Xcode needs the new files: pressing Run on the folder you already have reinstalls the old version.
1. Download the new **SelfTapeReader-iPhone.zip** and unzip it.
2. In Xcode, close the old project (File → Close Window), then File → Open the new **SelfTapeReader.swiftpm**. Pick your Apple ID under Signing & Capabilities if it asks.
3. Press **▶ Run**. The listening log then shows "build 4" or later.

## Every 7 days

When the app stops opening, plug the iPhone in, open **SelfTapeReader.swiftpm** in Xcode and press **▶ Run** again. Your scripts, settings and audition log stay where they were.

## Good to know

- The app shows the live website, so updates to the reader arrive by themselves. You only need Xcode again for the 7-day refresh or if the iPhone part itself changes.
- The app keeps its own scripts, separate from Safari. Import your sides again, or use **Copy for another device** on the Script tab of the website and **Paste text instead** in the app.
- Takes stay in the app's **Takes** list on the Record tab, with Play, Save, Best and Delete. **Save** opens the share sheet: **Save Video** puts it in Photos, and Files, Mail and AirDrop work too. Deleting the app deletes takes you haven't saved.
- For more natural reader voices, download an Enhanced or Premium voice on the iPhone in **Settings → Accessibility → Spoken Content → Voices**, then reopen the app.
- It needs an internet connection the first time it opens. After 3 minutes or more in the background it reloads the website, so updates arrive without closing the app.
- If the reader misses a cue, open Settings on the Record tab, tap **Copy listening log** and paste it into a message: it shows what was heard on each of your lines.

## How it fits together (for whoever works on it next)

`ReaderViewController` loads https://tomrouvray-ux.github.io/self-tape-reader/ in a `WKWebView` and handles messages the page posts to `window.webkit.messageHandlers.reader`:

| Page sends | App does | App replies via `window.__nativeEmit` |
|---|---|---|
| `srStart {id, lang}` / `srStop {id}` / `srContext {id, text}` | `SpeechEngine`: SFSpeechRecognizer (Apple's servers when online, on-device when not), restarted automatically; `srContext` starts a fresh recognition primed with the next line's words | `srStart`, `srResult {id, i, text, final}`, `srEnd`, `srError`, `voice {id, on}` (talking or not, from the mic level) |
| `voices`, `speak {id, text, voice, lang, rate, volume}`, `playClip {id, data}`, `stopSpeech` | `VoiceEngine`: AVSpeechSynthesizer and AVAudioPlayer | `voices {list}`, `spoke {id}`, `clipDone {id}` |
| `camStart {front, mirror}`, `camStop`, `camMirror {on}`, `recStart`, `recStop` | `CameraEngine`: AVCaptureSession preview behind the see-through page, AVAssetWriter to MP4, kept in Documents/Takes | `camReady`, `camError {message}`, `recSaved {ok, file, dur, size, thumb, message}` |
| `takePlay {file}`, `takeShare {file, name}`, `takeDelete {file}` | `Takes`: AVPlayerViewController, share sheet, delete | |

While the camera runs, its microphone feeds speech recognition, so only one thing uses the microphone at a time. The page splits Apple's single growing transcript into phrases at pauses, so the cueing code sees results shaped like Chrome's.
