# Teach Aloud backend · 0.6.0

The Windows game connects to a remote HTTPS service. Only the server runs
the classroom backend. For a server deployment, use Python 3.11+ in a
dedicated environment and provide `OPENAI_API_KEY` and `LEO_SESSION_TOKEN`
through service secrets. Give the player only the session token. Use
1–256 printable ASCII characters without spaces for client compatibility.

```sh
python3 -m pip install -r ai/requirements.txt
python3 ai/server.py --port 8800
```

The service binds to `127.0.0.1`. Run it under a supervisor. Put the routes
below behind one HTTPS origin and path prefix. Preserve `X-Leo-Token` on all
requests. For `GET /live`, forward the HTTP/1.1 WebSocket upgrade and
`X-Teach-Aloud-Slide` header. Allow at least 60 seconds of proxy idle time.
Disable response buffering for streamed speech. The server verifies the
token before the upgrade and accepts native clients with no browser Origin.
Without the optional `websockets` dependency, the client uses HTTP.

## Push-to-talk

1. The game keeps a WSS connection while active. The server sends
   `{"type":"ready","rate":24000}`. A client requesting
   `X-Teach-Aloud-Slide: 1` also receives `"slide_image":true` when the
   server has a PNG validator. Only the boolean `true` enables live images.
2. On press, send `{"type":"begin"}`. Optional `actor` and `speed` together
   let the server configure a separate Realtime speech session in parallel.
   It waits for `session.updated`. No reply text or synthesis is requested yet.
3. Stream mono little-endian PCM16 at 24 kHz in binary messages, normally
   3,840 bytes (80 ms), at most 16 KiB each. A late handshake can catch up
   from buffered samples. `cancel` abandons an uncommitted recording.
4. Release sends the remaining samples and a JSON `commit` with `context`
   and optional `slide_image`. The client accepts 0.2–30 seconds. Audible
   overflow cancels the recording. A quiet tail can be discarded. After one
   extra second of silence or 31 seconds held, the game releases the live
   slot and retains valid audio for HTTP on release.
5. The upstream session requires `turn_detection: null`. A live commit and
   response request are sent in order. The server waits for the matching
   committed audio item, its transcript and the proposed tool result before
   returning `{"type":"turn","data":...}`. A retry can reuse the same PCM,
   scene and slide once. Conflicting pupil or color references block actions.
6. The game validates actions and chooses when to send `speak` with the final
   text, actor and speed. A changed voice or speed requires a fresh settings
   acknowledgement. Speech streams as `start`, `audio`, then `done`.
   An error or disconnect after playback starts cannot trigger a replay.

### Limits and recovery

| Boundary | Limit |
|---|---|
| Server concurrency | Four live connections. One classroom operation at a time, with separate slots for coaching and line feedback. |
| Live connection | 5 s client handshake. Idle ping every 20 s, 10 s pong deadline. Server idle timeout 50 s, recording window 36 s with at most 12 s between reads. |
| Live decision | 6 s setup, 3 s append, 9 s first decision. Up to 24 s for both decision attempts after recording, before any dialogue repair. |
| Speech | 6 s setup, up to 8 s waiting on preparation, 17 s per synthesis attempt. A retry is possible only before the server emits audio. |
| Client request deadlines | 5 s health, 65 s turn, 45 s speech or slide, 40 s coach, 36 s automatic line check. These are per request, not end-to-end promises. |
| Message sizes | 128 KiB per ordinary live message. With slide support, `ready.max_slide_commit_bytes` raises the whole image commit limit to 1 MiB including context and base64. Without this field, clients keep the 128 KiB limit. 8 MiB per HTTP body. Serialized context up to 32 KiB. Typed input up to 1,000 characters. |
| PNG | Base64, at most 3 MiB decoded. Server checks the PNG signature, IHDR and dimensions up to 8,192 per side. |

An older server, a large slide or an unavailable live path uses `POST /turn`
with the complete recording. A disconnect after commit can cause one
recovery POST containing the same audio, context and image. It cannot
guarantee that the original upstream request never ran. A pre-connect
failure or busy response can allow one retry of a normal HTTP turn.

## HTTP contract

Send JSON POST bodies. Successful classroom responses use `source: "cloud"`.

| Route | Request | Successful response |
|---|---|---|
| `GET /health` | None | `{ok, has_key, mode, source, cloud_status, blocked, error, speech_stream, live_voice, coach, line_feedback}` |
| `POST /turn` | `{audio, context, slide_image?}` or `{text, context, slide_image?}` | `{ok, actor, speech, actions, transcript, uncertain, source, incomplete?, repeat_previous?}` |
| `POST /speak` | `{text, actor, speed, stream?}` | `{ok, audio, source}` or NDJSON |
| `POST /slide` | `{image}` | `{ok, description, question, source}` |
| `POST /coach` | `{mode, lesson, words, turns, scene}` | Hint or review fields, without classroom actions |
| `POST /coach` | `{mode:"line", text, lesson, turns, scene}` | `{ok, source, mode, original, correction, advice, changed, skip?}` |

HTTP audio is base64 WAV PCM16. Input accepts mono or stereo at 8–48 kHz
for up to 30 seconds. Output is mono at 24 kHz. A spoken line has at most
12 words. Actors are `leo` (Echo) and `max` (Ballad). Speed defaults to 1.0,
range 0.25–1.5. With `stream: true`, `application/x-ndjson` starts with
`source: "cloud"` and `rate: 24000`. Each `audio.delta` carries base64 PCM16.
Only completed playback enters the in-memory replay slot.

`/health` checks backend state without contacting OpenAI. `cloud_status` is
`unchecked`, `available`, `unavailable` or `no_key`. HTTP failures return
`{ok:false,error}` before streaming starts. A blocking access or quota
failure stops further provider calls until the operator restarts the backend.

## Lesson data

- The game can send 12 recent classroom lines. The pupil prompt uses up to
  four, plus relevant scene facts, pending clarification, visible objects,
  slide metadata and up to two practice words or a course goal.
  `room_air` carries simulated integer `temperature_c` (17–23) and boolean
  `draft`. Direct address can select a different pupil and replaces the
  previous pupil's visibility, holding and pending-reference shortcuts.
- Each proposed action has `verb`, `object` and `target`. The server may
  request one corrected plan or a replacement line. A repaired line grants
  no actions. Uncertain or unfinished voice turns do not count as attempts
  for scoring. A literal repeat of the last matching pupil line returns no
  actions. Typed repeat requests can bypass generation. Voice still needs
  recognition. The client can play the original clip if the pupil, line and speed
  match. It may also reuse one complete “Okay.” recording per pupil at the
  same speed. [Voice and replay checks](../tests/VOICE.md).
- An active slide can supply metadata without a picture. The client attaches
  a PNG on a marked enlarged slide for voice, on a marked or explicitly
  referenced active slide for text, and on a teacher-requested slide question
  via `/slide`. The image travels with the voice turn, without a separate
  analysis request. If the pupil says the pointer is invisible on an imported
  image, the server can ask the cloud model to inspect that image once at
  higher detail. This check can replace speech only. On the built-in diagrams
  the client supplies the name of the marked part from eight fixed labels.
  Outside slide mode, `request_kind: "student_question"`
  asks the selected pupil for a question.
- Typed dialogue, slide analysis and private coaching use Responses.
  A hint returns `clue` and `words`. A review returns `praise`, `example`,
  `correction` and `advice`. Coaching sends selected words, scene facts and
  up to 12 recent turns. Automatic feedback can send an eligible teacher
  line of up to 340 characters and four previous turns. The game ignores
  stale or skipped results. These requests omit audio, slide images and
  the full D24 vocabulary file.
- The backend streams recordings in memory. Application logs contain
  timings and outcome codes. The game stores lesson history locally.
  Cancellation stops an unfinished turn. It cannot retract audio chunks
  already sent to the server or provider.
  Client timings distinguish first PCM, playback start and estimated
  device output. The estimate does not measure sound at the listener.

Run `python3 -B -m unittest discover -s qa/ai -v` from the repository root.
Tests use loopback and simulated OpenAI events. See [voice checks](../tests/VOICE.md).
