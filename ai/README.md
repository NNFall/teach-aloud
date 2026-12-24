# Teach Aloud backend

Run the backend on the game server with Python 3.11 or later. The Windows
game connects to the configured HTTPS server and needs no Python installation.

Set `OPENAI_API_KEY` and `LEO_SESSION_TOKEN` through the server's environment
or service secret configuration. Keep the OpenAI key on the server. Provide
the game session token separately to the authorized player.

```sh
# In a dedicated virtual environment, install support for the /live route.
python3 -m pip install -r ai/requirements.txt
python3 ai/server.py --port 8800
```

The backend binds to `127.0.0.1`. Serve its routes through your HTTPS reverse
proxy, forwarding the `X-Leo-Token` header. Allow the HTTP routes below and
disable proxy buffering for streamed speech. Run the backend under the server's
process supervisor. Classroom turns, private hints or reviews, and automatic phrase checks
each have an independent request slot.

## Push-to-talk WebSocket

Expose `GET /live` on the same HTTPS origin and path prefix. Forward a WebSocket
upgrade over HTTP/1.1 with the Upgrade and Connection headers, preserve the
session header and allow at least 60 seconds of idle time. The server verifies
the token before upgrading. The native game sends no browser Origin. Without
the optional package, `live_voice` is false and the client uses the HTTP routes.

After the server sends `ready` (rate 24000), the client can send `ping` or
`begin` as JSON. While the button is down, send binary little-endian mono PCM16
chunks at 24 kHz, normally 80 ms each. `cancel` abandons the current recording.
Release sends `{"type":"commit","context":{...}}`. The server accepts 0.2–30
seconds of audio. The `turn` event contains the checked result under `data`.
After game validation the client can send `speak` with text, actor and speed.
It receives the same start/audio/done events as the streaming HTTP endpoint.

The game keeps the authenticated connection to the classroom server open
while active. Each press starts separate upstream OpenAI Realtime connections
for the spoken turn and its voice reply. The latter is prepared in parallel.
The game can reuse the previous fully played question for an exact repeat
when text, pupil and speed match. Server logs contain stage timings and
outcome codes. Client latency logs stop at playback start, before any device
output delay.

## HTTP contract

Every request uses `X-Leo-Token`. Send POST bodies as `application/json`.

| Route | Request | Successful response |
|---|---|---|
| `GET /health` | None | `{ok, has_key, mode, source, cloud_status, blocked, error, speech_stream, live_voice, coach, line_feedback}` |
| `POST /turn` | `{audio, context, slide_image?}` or `{text, context, slide_image?}` | `{ok, actor, speech, actions, transcript, uncertain, source}` |
| `POST /speak` | `{text, actor, speed, stream?}` | `{ok, audio, source}` or NDJSON |
| `POST /slide` | `{image}` | `{ok, description, question, source}` |
| `POST /coach` | `{mode, lesson, words, turns, scene}` | Hint or review fields, without classroom actions |
| `POST /coach` | `{mode:"line", text, lesson, turns, scene}` | `{ok, source, mode, original, correction, advice, changed, skip?}` |

Audio uses base64 WAV PCM16. A recorded turn supports mono or stereo at
8–48 kHz, for up to 30 seconds. Audio returned by `/speak` is mono at 24 kHz.
Image fields use base64 PNG. The actor is `leo` or `max` and each action
contains `verb`, `object` and `target`. The default speed is 1.0, with a
range of 0.25 to 1.5. Leo uses Echo and Max uses Ballad. Replaying a reply
uses the captured sound in memory without a new server request.

With `stream: true`, the response is `application/x-ndjson`. A `start` event
with `source: "cloud"` and `rate: 24000` precedes `audio` events. Each
`delta` is a base64 chunk of mono signed 16-bit little-endian PCM. A `done`
event indicates completion. Discard incomplete audio on `error` or premature
disconnect. The default non-streaming response is a base64 WAV.

The HTTP fallback sends a complete recording on release. Both transports use
OpenAI Realtime with automatic turn detection disabled. Only an explicit commit
asks for a response. Realtime returns a function
tool result containing the pupil's intended actions and reply. The game checks
and executes those actions. Realtime synthesizes the verified short reply.
Typed turns and individual slide analysis use the official OpenAI Responses API.
An uncertain recording or a transient connection failure can trigger one
additional recognition attempt on the same recording. Conflicting recognition
of a pupil name or object color prevents actions.

The classroom context can include up to two `practice_words`. For a map task
the client sends the Russian `practice_goal` and an empty word list to the
pupil. The learner can request an English cue separately. The route and
D24 scheduling live in the game. No CSV or lesson progress file is needed
on the server.

Pupil dialogue uses the latest utterance, up to four previous lines, active
slide details and relevant classroom state. Only a genuine request for a
missing reference continues an action. A narration or naming exercise should
not trigger a pickup. For specific dialogue mismatches the server can ask
for one replacement line without granting any action. An unfinished fragment
returns `incomplete: true` and a request to finish. The game excludes that
voice attempt from the score. Unreliable audio has `uncertain: true`.

`request_kind: "student_question"` prompts the selected pupil to ask the
teacher a question about the current exercise. The separate text coach
uses Responses on demand. A hint returns `clue` and `words`. A review
returns `praise`, `example`, `correction` and `advice`. Only reliable
teacher turns can supply correction examples. The game sends up to 12 recent
turns, selected vocabulary and brief scene facts to the coach. Audio, slide
images and the complete vocabulary file stay out of coaching requests.
With automatic feedback enabled, the client can also submit a short accepted
teacher turn (340 characters or fewer) with up to four previous turns.
A separate Responses call checks the sentence after conservative disfluency
cleanup. The client ignores stale results and responses marked `skip`.
A pupil never receives the private corrections or the review.
The client can retry once when connection setup fails or the classroom slot
is busy. When the cloud proposes an invalid reference, the server can request
one corrected plan before the game executes any step.
Server application logs record timing and outcome codes without raw speech
or dialogue. The game stores its own lesson history on the player's device.

`/health` reports backend state without contacting OpenAI. The possible
`cloud_status` values are `unchecked`, `available`, `unavailable` and
`no_key`. Errors return `{ok:false,error}`. If OpenAI refuses access or
returns a quota error, the service reports it and stops further provider calls
until the server operator restarts the backend. The game can keep using the
classroom while the AI connection is unavailable.

## Tests

```sh
python3 -B -m unittest discover -s qa/ai -v
```

The tests use synthetic requests against a loopback server and mock OpenAI
events. They require no API key.
