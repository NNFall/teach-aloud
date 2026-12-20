# Teach Aloud backend

Run the backend on the game server with Python 3.11 or later. The Windows
game connects to the configured HTTPS server and needs no Python installation.

Set `OPENAI_API_KEY` and `LEO_SESSION_TOKEN` through the server's environment
or service secret configuration. Keep the OpenAI key on the server. Provide
the game session token separately to the authorized player.

```sh
python3 ai/server.py --port 8800
```

The backend binds to `127.0.0.1`. Serve its routes through your HTTPS reverse
proxy, forwarding the `X-Leo-Token` header. The backend accepts one active
OpenAI request at a time. Run it under the server's process supervisor.

## HTTP contract

Every request uses `X-Leo-Token`. Send POST bodies as `application/json`.

| Route | Request | Successful response |
|---|---|---|
| `GET /health` | None | `{ok, has_key, mode, source, cloud_status, blocked, error}` |
| `POST /turn` | `{audio, context, slide_image?}` or `{text, context, slide_image?}` | `{ok, actor, speech, actions, transcript, uncertain, source}` |
| `POST /speak` | `{text, actor, speed}` | `{ok, audio, source}` |
| `POST /slide` | `{image}` | `{ok, description, question, source}` |

Audio uses base64 WAV PCM16. A recorded turn supports mono or stereo at
8–48 kHz, for up to 30 seconds. Audio returned by `/speak` is mono at 24 kHz.
Image fields use base64 PNG. The actor is `leo` or `max` and each action
contains `verb`, `object` and `target`. The server defaults to a speech speed of 0.7. The game requests 0.62 for listening practice. Leo uses the cedar voice and Max uses ash. Replaying a reply reuses the captured sound without a new server request.

The game sends a completed microphone recording after the user releases the
push-to-talk button. The backend submits it to OpenAI Realtime via the official
WebSocket with automatic turn detection disabled. Realtime returns a function
tool result containing the pupil's intended actions and reply. The game checks
and executes those actions. Realtime synthesizes the verified short reply.
Typed turns and individual slide analysis use the official OpenAI Responses API.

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
