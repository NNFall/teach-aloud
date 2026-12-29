# Voice and listening checks · 0.6.0

Run from the repository root with Godot 4.8 and an imported `game/` project.
The Windows console executable can replace `godot`. Keep `--no-service`
after the argument separator. Scene tests use that flag to avoid live
classroom requests and normal lesson persistence. The Dummy audio driver
does not exercise the physical microphone or speakers.

```powershell
$checks = 'voice', 'live_voice', 'voice_startup', 'live_slide', 'stream',
          'voice_hud', 'listening', 'history_storage', 'slide_view', 'robot_demo', 'window_station'
foreach ($check in $checks) {
    godot --headless --audio-driver Dummy --path game --script "../tests/$check.gd" -- --no-service
    if ($LASTEXITCODE -ne 0) { throw "Failed check $check" }
}
```

Look for exit code 0 and `QA_RESULT failures=0` for each suite.
`window_station.gd` prints `WINDOW_STATION` with its own check and failure
counts. The TLS rejection test deliberately uses a self-signed certificate.
The WebSocket redirect test deliberately returns HTTP 302. Godot can report
handshake errors in those two negative cases. Check the corresponding
assertions and final result.

| Script | What to verify |
|---|---|
| `voice.gd` | Loopback authentication, URL and TLS checks, device changes, held controls, WAV, text, slides, busy/timeout handling and access denial |
| `live_voice.gd` | Binary PCM before release, explicit commit, cancellation, 30-second limit, disconnect recovery, old-server HTTP fallback, replay matching and one completed “Okay.” recording per pupil with a speed check |
| `voice_startup.gd` | Late WSS readiness, exact buffered samples, optional pupil/speed, rapid restarts, countdown and overflow. A quiet tail keeps a valid recording. Audible overflow or dropped capture frames prevent a partial command. |
| `live_slide.gd` | A marked PNG fits the negotiated live message or falls back to HTTP. Check UTF-8 size, lost connection, cancellation and absence of slide data in the next ordinary turn. |
| `stream.gd` | Playback before response completion, mouth animation, drain, interruptions and retry rules |
| `voice_hud.gd` | Voice states and hints at two viewport sizes |
| `history_storage.gd` | Immediate delivery of lesson events during blocked storage, coalescing, pending writes on exit, retry and exact saved Unicode. |
| `listening.gd` | Enter, Q, Tab, J, K and mouse controls. Local replay keeps the original speaker. A flagged exact repeat preserves clarification, scoring and hint state. |
| `slide_view.gd` | Enlarged slide, marker and classroom input isolation |
| `robot_demo.gd` | Bench focus, projection, classroom restoration and speaker identity |
| `window_station.gd` | The displayed simulated temperature and draft agree with the lesson context |

The client fixtures supply synthetic PCM and use loopback or in-memory
responses. They require no OpenAI access. For the backend, install the
optional dependency in `ai/requirements.txt` to include WebSocket tests, then run
`python3 -B -m unittest discover -s qa/ai -v`. The backend tests simulate
provider events, including speech settings acknowledgement, cancellation,
slide validation and repeat requests.

## Interpreting latency

For a completed voice exchange, inspect `voice.last_voice_latency` at
`speech_started` or the `voice_latency` line containing `speech_transport`.
Group results by `turn_transport` and `speech_transport`. A memory replay
does not measure cloud synthesis. Compare the first turn, later turns and
interruptions separately.

- `release_to_turn_ms` ends when the game receives a checked turn.
- `release_to_first_pcm_ms` ends at the first decoded audio data.
- `release_to_speech_started_ms` ends at player start.
  `turn_to_speech_started_ms` isolates the interval after the turn arrived.
- `release_to_output_estimate_ms` adds time to the next mix and the audio
  driver's output latency. It cannot establish when a listener heard sound.

These checks do not establish remote service availability, recognition
quality, microphone noise tolerance, real device latency or naturalness
of either pupil's voice. See the [backend protocol](../ai/README.md)
and [game contract](../docs/CONTRACT.md).
