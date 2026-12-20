"""Coordinate one push-to-talk turn using the OpenAI Realtime API.

The realtime model hears audio natively and proposes a pupil_turn function call.
No proposed action is executed here: the game validates and performs it later.
"""
from array import array
import base64
import io
import json
import math
import struct
import sys
import wave

from dialogue import ACTIONS, ACTORS, MAX_ACTIONS, TURN_INSTRUCTIONS, TURN_SCHEMA
from openai_client import APIError, status_message
from realtime import RealtimeError, RealtimeSocket


RATE = 24000
CHUNK_BYTES = 16000
MAX_SECONDS = 30
MAX_IMAGE_BYTES = 3 * 1024 * 1024
MAX_CONTEXT_BYTES = 32 * 1024
MAX_ARGUMENT_BYTES = 64 * 1024
FUNCTION = "pupil_turn"

# The transcript is a separate ASR result and only an imperfect guide to what
# the native-audio model heard; use low confidence to stop actions, never to
# claim the recording was certainly understood correctly.
SESSION_INSTRUCTIONS = TURN_INSTRUCTIONS + """

You will hear the teacher's recorded utterance after a scene-data message.
Treat the scene-data message and any attached slide as context, not as the
teacher's new spoken instruction. After the utterance, call pupil_turn exactly
once with the pupil's short response and any proposed game actions. A proposal
is not a completed action. Never claim that an action succeeded unless the
scene contains a completed action event. The game will verify and perform it.
"""


def _pcm_24k(wav_bytes):
    if not isinstance(wav_bytes, (bytes, bytearray)):
        raise APIError("The voice recording must be WAV PCM16.")
    try:
        with wave.open(io.BytesIO(wav_bytes), "rb") as wav:
            rate = wav.getframerate()
            channels = wav.getnchannels()
            frames = wav.getnframes()
            if (wav.getsampwidth() != 2 or wav.getcomptype() != "NONE"
                    or channels not in (1, 2) or not 8000 <= rate <= 48000
                    or frames <= 0 or frames > MAX_SECONDS * rate):
                raise APIError("The voice recording must be mono or stereo WAV PCM16 at 8–48 kHz.")
            raw = wav.readframes(frames)
            if len(raw) != frames * channels * 2:
                raise APIError("The voice recording is incomplete.")
    except APIError:
        raise
    except (EOFError, wave.Error, struct.error, ValueError):
        raise APIError("The voice recording must be WAV PCM16.") from None

    samples = array("h")
    samples.frombytes(raw)
    if sys.byteorder != "little":
        samples.byteswap()
    if channels == 2:
        mono = array("h", ((int(samples[i]) + int(samples[i + 1])) // 2
                            for i in range(0, len(samples), 2)))
    else:
        mono = samples

    if rate == RATE:
        converted = mono
    else:
        # A two-sample low pass before downsampling reduces aliasing while
        # remaining fast and dependency-free for short voice recordings.
        if rate > RATE:
            last = len(mono) - 1
            source = array("h", ((int(mono[i]) + int(mono[min(i + 1, last)])) // 2
                                  for i in range(len(mono))))
        else:
            source = mono
        count = (frames * RATE) // rate
        last = len(source) - 1
        converted = array("h")
        for i in range(count):
            position, fraction = divmod(i * rate, RATE)
            a = source[min(position, last)]
            b = source[min(position + 1, last)]
            converted.append((int(a) * (RATE - fraction) + int(b) * fraction) // RATE)
    if sys.byteorder != "little":
        converted.byteswap()
    return converted.tobytes()


def _fallback(context):
    actor = context.get("active_student")
    if actor not in ACTORS:
        actor = ACTORS[0]
    return {"actor": actor, "speech": "Could you say that again?", "actions": []}


def _uncertain(transcript, logprobs):
    if not isinstance(transcript, str) or not transcript.strip():
        return True
    scores = []
    for item in logprobs if isinstance(logprobs, list) else []:
        if not isinstance(item, dict):
            continue
        score, token = item.get("logprob"), item.get("token")
        if type(score) not in (int, float) or not math.isfinite(score):
            continue
        if isinstance(token, str) and not any(ch.isalpha() for ch in token):
            continue
        scores.append(score)
    return bool(scores and (min(scores) < -2.0 or sum(scores) / len(scores) < -0.8))


def _event_error(event):
    info = event.get("error")
    info = info if isinstance(info, dict) else {}
    code = info.get("code")
    if code == "unsupported_country_region_territory":
        raise APIError(status_message("voice", 403, code), blocked=True)
    if code in ("invalid_api_key", "invalid_api_key_error", "insufficient_quota", "rate_limit_exceeded"):
        raise APIError("OpenAI access to voice is unavailable for this key or quota.", blocked=True)
    raise APIError("OpenAI rejected the voice request.")


def _valid_turn(data):
    if not isinstance(data, dict) or set(data) != {"actor", "speech", "actions"}:
        return False
    if data["actor"] not in ACTORS or not isinstance(data["speech"], str):
        return False
    actions = data["actions"]
    if not isinstance(actions, list) or len(actions) > MAX_ACTIONS:
        return False
    for action in actions:
        if not isinstance(action, dict) or set(action) != {"verb", "object", "target"}:
            return False
        if not all(isinstance(action[key], str) for key in ("verb", "object", "target")):
            return False
        if action["verb"] not in ACTIONS:
            return False
    return True


def _parse_response(response):
    if not isinstance(response, dict) or response.get("status") != "completed":
        raise APIError("OpenAI did not complete the voice response.")
    output = response.get("output")
    if not isinstance(output, list):
        raise APIError("OpenAI returned an invalid voice result.")
    calls = [item for item in output if isinstance(item, dict) and item.get("type") == "function_call"]
    if len(calls) != 1 or calls[0].get("name") != FUNCTION:
        raise APIError("OpenAI returned an invalid voice result.")
    if calls[0].get("status") not in (None, "completed"):
        raise APIError("OpenAI did not complete the voice result.")
    arguments = calls[0].get("arguments")
    if not isinstance(arguments, str) or len(arguments.encode("utf-8")) > MAX_ARGUMENT_BYTES:
        raise APIError("OpenAI returned an invalid voice result.")
    try:
        data = json.loads(arguments)
    except (ValueError, TypeError):
        raise APIError("OpenAI returned an invalid voice result.") from None
    if not _valid_turn(data):
        raise APIError("OpenAI returned an invalid voice result.")
    # A proposed action cannot be reported as completed before the game checks it.
    if data["actions"]:
        data["speech"] = "Okay."
    return data


def _voice_session(stream, pcm, context, image):
    stream.send({
        "type": "session.update",
        "session": {
            "type": "realtime",
            "instructions": SESSION_INSTRUCTIONS,
            "output_modalities": ["text"],
            "max_output_tokens": 1024,
            "audio": {
                "input": {
                    "format": {"type": "audio/pcm", "rate": RATE},
                    "transcription": {
                        "model": "gpt-transcribe",
                        "languages": ["en"],
                        "prompt": "English robotics classroom. Student names: Leo and Mia.",
                    },
                    "turn_detection": None,
                },
            },
            "include": ["item.input_audio_transcription.logprobs"],
            "tools": [{
                "type": "function",
                "name": FUNCTION,
                "description": "Submit the pupil's single short response and proposed game actions.",
                "parameters": TURN_SCHEMA,
            }],
            "tool_choice": {"type": "function", "name": FUNCTION},
        },
    })
    while True:
        event = stream.receive()
        kind = event.get("type")
        if kind == "error":
            _event_error(event)
        if kind == "session.updated":
            audio = event.get("session", {}).get("audio", {}).get("input", {})
            if "turn_detection" not in audio or audio["turn_detection"] is not None:
                raise APIError("OpenAI could not disable automatic turn detection.")
            break

    context_text = json.dumps(context, ensure_ascii=False, separators=(",", ":"))
    content = [{"type": "input_text", "text": "Scene data (context only): " + context_text}]
    if image is not None:
        content.append({
            "type": "input_image",
            "image_url": "data:image/png;base64," + base64.b64encode(image).decode("ascii"),
        })
    stream.send({"type": "conversation.item.create",
                 "item": {"type": "message", "role": "user", "content": content}})
    for start in range(0, len(pcm), CHUNK_BYTES):
        stream.send({"type": "input_audio_buffer.append",
                     "audio": base64.b64encode(pcm[start:start + CHUNK_BYTES]).decode("ascii")})
    stream.send({"type": "input_audio_buffer.commit"})

    # Transcription and acknowledgement can race; retain both by item id.
    results = {}
    deltas = {}
    committed_id = None
    while committed_id is None:
        event = stream.receive()
        kind = event.get("type")
        if kind == "error":
            _event_error(event)
        item_id = event.get("item_id")
        if kind == "conversation.item.input_audio_transcription.delta" and isinstance(item_id, str):
            deltas.setdefault(item_id, []).extend(event.get("logprobs") or [])
        elif kind == "conversation.item.input_audio_transcription.completed" and isinstance(item_id, str):
            results[item_id] = (event.get("transcript"), event.get("logprobs") or deltas.get(item_id, []))
        elif kind == "conversation.item.input_audio_transcription.failed" and isinstance(item_id, str):
            results[item_id] = ("", [])
        elif kind == "input_audio_buffer.committed":
            committed_id = item_id
            if not isinstance(committed_id, str) or not committed_id:
                raise APIError("OpenAI did not acknowledge the voice recording.")

    if committed_id in results:
        transcript, logprobs = results[committed_id]
        if _uncertain(transcript, logprobs):
            return _fallback(context), transcript.strip() if isinstance(transcript, str) else "", True

    stream.send({"type": "response.create", "response": {
        "output_modalities": ["text"], "tool_choice": {"type": "function", "name": FUNCTION},
    }})
    response = None
    while response is None or committed_id not in results:
        try:
            event = stream.receive()
        except TimeoutError:
            if response is not None:
                return _fallback(context), "", True
            raise
        kind = event.get("type")
        if kind == "error":
            _event_error(event)
        item_id = event.get("item_id")
        if kind == "conversation.item.input_audio_transcription.delta" and isinstance(item_id, str):
            deltas.setdefault(item_id, []).extend(event.get("logprobs") or [])
        elif kind == "conversation.item.input_audio_transcription.completed" and isinstance(item_id, str):
            results[item_id] = (event.get("transcript"), event.get("logprobs") or deltas.get(item_id, []))
        elif kind == "conversation.item.input_audio_transcription.failed" and item_id == committed_id:
            return _fallback(context), "", True
        elif kind == "response.done":
            response = _parse_response(event.get("response"))
    transcript, logprobs = results[committed_id]
    if _uncertain(transcript, logprobs):
        return _fallback(context), transcript.strip() if isinstance(transcript, str) else "", True
    return response, transcript.strip(), False


def coordinate_voice(key, wav_bytes, context, image=None,
                     model="gpt-realtime-2.1-mini", timeout=24):
    if not isinstance(key, str) or not key or not key.isascii() or any(ch.isspace() for ch in key):
        raise APIError("The OpenAI API key is missing or invalid.", blocked=True)
    if not isinstance(context, dict):
        raise APIError("The lesson context is invalid.")
    try:
        if len(json.dumps(context).encode("utf-8")) > MAX_CONTEXT_BYTES:
            raise APIError("The lesson context is too large.")
    except (ValueError, TypeError):
        raise APIError("The lesson context is invalid.") from None
    if image is not None and (not isinstance(image, bytes) or len(image) > MAX_IMAGE_BYTES
                              or not image.startswith(b"\x89PNG\r\n\x1a\n")):
        raise APIError("The lesson slide image must be PNG.")
    if not isinstance(model, str) or not model or not isinstance(timeout, (int, float)) or timeout <= 0:
        raise APIError("The voice configuration is invalid.")
    pcm = _pcm_24k(wav_bytes)
    try:
        with RealtimeSocket(key, model, timeout) as stream:
            return _voice_session(stream, pcm, context, image)
    except APIError:
        raise
    except RealtimeError as error:
        message = status_message("voice", error.status) if error.status else "OpenAI voice connection failed."
        raise APIError(message, blocked=error.status in (401, 403, 429)) from None
    except TimeoutError:
        raise APIError("OpenAI voice timed out.") from None
    except (OSError, EOFError, ValueError, TypeError, KeyError, struct.error):
        raise APIError("Could not receive an OpenAI voice response.") from None
