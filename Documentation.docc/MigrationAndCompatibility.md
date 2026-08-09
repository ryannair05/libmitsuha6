# Migration and Compatibility

Use ``MSHFView/start()`` and ``MSHFView/stop()``. Do not create per-view audio
sources or processors, and do not pass producer PIDs: every subscriber receives
features for the same selected system mix. Map the old FFT preference to
``MSHFView/audioFeatureMode``. Use ``MSHFView/keepsAudioCaptureWarm`` instead of
the former `disableBatterySaver` double negative.

Applications and SpringBoard injection targets remain responsible for their
own playback and surface eligibility. The library deliberately contains no
MediaRemote or SpringBoard policy.
