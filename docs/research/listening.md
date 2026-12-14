# From a recording to an action

[Voice Memos on Mac](https://support.apple.com/en-euro/guide/voice-memos/vm4a03609f0d/3.2/mac/26) lets the listener find a term in a transcript and return to that moment in the recording. [Audition’s marker workflow](https://helpx.adobe.com/audition/desktop/editing-audio-files/markers.html) distinguishes single positions and intervals. A shortcut during playback captures the moment before the listener loses it.

In Daymark, those two paths lead to the same clip. The marker key leaves playback running, whereas selecting a range pauses at its start to allow a loop or annotation. Only a saved caption supplies a quote. The recording need not have captions for the listener to mark it, take notes or create follow-ups. Task completion and clip review are independent.

The [WebVTT cue timing rules](https://www.w3.org/TR/webvtt1/#webvtt-cue-timings) require nondecreasing starts and positive intervals, and allow speech to overlap. Daymark keeps millisecond offsets and highlights every matching caption. Its importer accepts a plain-text subset and preserves the preceding transcript if any cue fails.

[AVAudioFile](https://developer.apple.com/documentation/avfaudio/avaudiofile) provides sampled audio for peak measurements. [AVAudioPlayer](https://developer.apple.com/documentation/avfaudio/avaudioplayer) plays the checked local bytes. File checks run only during selection, relinking or explicit playback. A dashboard, search result or copied link can identify an interval without touching the original file.
