"""Coordinate one push-to-talk turn using the OpenAI Realtime API.

The realtime model hears audio natively and proposes a pupil_turn function call.
No proposed action is executed here: the game validates and performs it later.
"""
from array import array
import base64
from contextlib import contextmanager
import errno
import io
import json
import logging
import math
from queue import Empty, Queue
import re
import socket
import ssl
import struct
import sys
from threading import Thread
import time
import wave

from dialogue import ACTIONS, ACTORS, MAX_ACTIONS, TURN_INSTRUCTIONS, TURN_SCHEMA, model_context
from openai_client import APIError, _LiveConnection, status_message
from realtime import RealtimeError, RealtimeSocket


RATE = 24000
CHUNK_BYTES = 16000
MAX_SECONDS = 30
LIVE_SETUP_SECONDS = 6
LIVE_APPEND_SECONDS = 3
LIVE_FIRST_DECISION_SECONDS = 9
MIN_LIVE_PCM_BYTES = RATE * 2 // 10
MAX_LIVE_PCM_BYTES = RATE * 2 * MAX_SECONDS
MAX_IMAGE_BYTES = 3 * 1024 * 1024
MAX_CONTEXT_BYTES = 32 * 1024
MAX_ARGUMENT_BYTES = 64 * 1024
FUNCTION = "pupil_turn"
MAX_VOICE_SECONDS = 32
ATTEMPT_SECONDS = 15
MIN_RETRY_SECONDS = 2
TEMPORARY_HTTP_STATUSES = {408, 500, 502, 503, 504}
BLOCKED_HTTP_STATUSES = {401, 403, 429}
BLOCKED_CODES = {
    "invalid_api_key", "invalid_api_key_error", "insufficient_quota", "rate_limit_exceeded",
    "authentication_error", "permission_error", "permission_denied", "rate_limit_error",
}
TEMPORARY_CODES = {"server_error", "internal_server_error", "service_unavailable", "overloaded_error"}
TRANSIENT_ERRNOS = {
    errno.ECONNABORTED, errno.ECONNREFUSED, errno.ECONNRESET, errno.EPIPE,
    errno.ETIMEDOUT, errno.ENETDOWN, errno.ENETUNREACH, errno.EHOSTUNREACH,
}
NAME_WORDS = set(ACTORS)
COLOR_WORDS = {
    "red", "blue", "yellow", "green", "orange", "white", "black", "gray",
    "purple", "pink", "brown",
}
ARTICLES = {"a", "an", "the"}
LOG = logging.getLogger("teach_aloud")

# The transcript is a separate ASR result and only an imperfect guide to what
# the native-audio model heard; use low confidence to stop actions, never to
# claim the recording was certainly understood correctly.
SESSION_INSTRUCTIONS = TURN_INSTRUCTIONS + """

You will hear the teacher's recorded utterance after a scene-data message.
Listen to the whole newest utterance and decide what the teacher is saying
before looking for scene references. Do not recover missing words from the
slide, scene or old conversation. If you did not hear enough, ask the teacher
to repeat or finish. Then call pupil_turn exactly once with the pupil's short
reply and any proposed game actions. The game will verify and perform them.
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


class _UncertainRecognition(Exception):
    def __init__(self, reason, transcript=""):
        super().__init__(reason)
        self.reason = reason
        self.transcript = transcript


class _RetryableVoiceError(APIError):
    def __init__(self, message, reason):
        super().__init__(message)
        self.reason = reason
        self.transcript = ""


def _uncertain(transcript, logprobs):
    if not isinstance(transcript, str) or not transcript.strip():
        return True
    scores = []
    weak_articles = []
    for item in logprobs if isinstance(logprobs, list) else []:
        if not isinstance(item, dict):
            continue
        score, token = item.get("logprob"), item.get("token")
        if type(score) not in (int, float) or not math.isfinite(score):
            continue
        if isinstance(token, str):
            if not any(ch.isalpha() for ch in token):
                continue
            if token.strip().casefold() in ARTICLES and score < -0.8:
                weak_articles.append(score)
                continue
        scores.append(score)
    # A single weak article can be harmless, provided the other words were clear.
    if len(weak_articles) != 1 or not scores or min(scores) < -0.8:
        scores.extend(weak_articles)
    return bool(scores and (min(scores) < -2.0 or sum(scores) / len(scores) < -0.8))


def _reference_conflict(first, second, *, assembly=False):
    first_words = re.findall(r"[^\W\d_]+", first.casefold().replace("grey", "gray"))
    second_words = re.findall(r"[^\W\d_]+", second.casefold().replace("grey", "gray"))
    if first and second and (assembly or {"give", "pass", "hand"}.intersection(first_words + second_words)):
        negative = r"\b(?:not|never|don['’]t)\b"
        if bool(re.search(negative, first, re.I)) != bool(re.search(negative, second, re.I)):
            return True
    groups = [COLOR_WORDS, NAME_WORDS]
    if assembly:
        groups.extend(({"left", "right"}, {"wheel", "sensor", "battery"}))
        # A retry can agree about a part while reversing the requested change.
        install = {"attach", "install", "add", "fit", "insert", "mount", "connect", "put"}
        remove = {"remove", "detach", "disconnect", "off"}
        if ((install.intersection(first_words) and remove.intersection(second_words))
                or (remove.intersection(first_words) and install.intersection(second_words))):
            return True
    for references in groups:
        earlier = tuple(dict.fromkeys(word for word in first_words if word in references))
        later = tuple(dict.fromkeys(word for word in second_words if word in references))
        if earlier and later and earlier != later:
            return True
    return False


def _event_error(info, *, transcription=False):
    info = info if isinstance(info, dict) else {}
    code, kind, status = (info.get(field) for field in ("code", "type", "status"))
    if code == "unsupported_country_region_territory":
        raise APIError(status_message("voice", 403, code), blocked=True)
    if type(status) is int and status in BLOCKED_HTTP_STATUSES:
        raise APIError(status_message("voice", status), blocked=True)
    if any(isinstance(value, str) and value in BLOCKED_CODES for value in (code, kind)):
        raise APIError("OpenAI access to voice is unavailable for this key or quota.", blocked=True)
    if (kind == "invalid_request_error" or info.get("param")
            or isinstance(code, str) and code.startswith(("invalid_", "missing_", "unsupported_"))
            or type(status) is int and 400 <= status < 500 and status != 408):
        raise APIError("OpenAI rejected the voice request.")
    if transcription:
        raise _UncertainRecognition("transcription_failed")
    if (type(status) is int and status in TEMPORARY_HTTP_STATUSES
            or any(isinstance(value, str) and value in TEMPORARY_CODES for value in (code, kind))):
        raise _RetryableVoiceError("OpenAI voice is temporarily unavailable.", "upstream_temporary")
    raise APIError("OpenAI rejected the voice request.")


def _connection_error(error):
    if isinstance(error, RealtimeError):
        status = error.status
        message = status_message("voice", status) if status else "OpenAI voice connection failed."
        if status is None or status in TEMPORARY_HTTP_STATUSES:
            return _RetryableVoiceError(message, "upstream_temporary" if status else "connection")
        return APIError(message, blocked=status in BLOCKED_HTTP_STATUSES)
    if isinstance(error, TimeoutError):
        return _RetryableVoiceError("OpenAI voice timed out.", "timeout")
    message = "Could not receive an OpenAI voice response."
    if (isinstance(error, (ConnectionError, EOFError, ssl.SSLEOFError))
            or isinstance(error, socket.gaierror) and error.errno == socket.EAI_AGAIN
            or getattr(error, "errno", None) in TRANSIENT_ERRNOS):
        return _RetryableVoiceError(message, "connection")
    return APIError(message)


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
        if isinstance(response, dict) and response.get("status") == "failed":
            details = response.get("status_details")
            if isinstance(details, dict) and details.get("error"):
                _event_error(details["error"])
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


def _start_voice_session(stream):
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
                        "prompt": "English robotics classroom. Student names: Leo and Max.",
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
            _event_error(event.get("error"))
        if kind == "session.updated":
            audio = event.get("session", {}).get("audio", {}).get("input", {})
            if "turn_detection" not in audio or audio["turn_detection"] is not None:
                raise APIError("OpenAI could not disable automatic turn detection.")
            return


def _send_context(stream, context, image=None):
    context_text = json.dumps(model_context(context), ensure_ascii=False, separators=(",", ":"))
    content = [{"type": "input_text", "text": "Lesson context (before the new audio): " + context_text}]
    if image is not None:
        content.append({
            "type": "input_image",
            "image_url": "data:image/png;base64," + base64.b64encode(image).decode("ascii"),
        })
    stream.send({"type": "conversation.item.create",
                 "item": {"type": "message", "role": "user", "content": content}})


def _send_pcm(stream, pcm):
    for start in range(0, len(pcm), CHUNK_BYTES):
        stream.send({"type": "input_audio_buffer.append",
                     "audio": base64.b64encode(pcm[start:start + CHUNK_BYTES]).decode("ascii")})


def _request_voice_response(stream):
    stream.send({"type": "response.create", "response": {
        "output_modalities": ["text"], "tool_choice": {"type": "function", "name": FUNCTION},
    }})


def _commit_voice(stream, *, eager=False):
    started = time.monotonic()
    stream.send({"type": "input_audio_buffer.commit"})
    # Realtime processes the events on one ordered WebSocket. The reply is still
    # gated on the acknowledgement and the transcript of its specific audio item.
    if eager:
        _request_voice_response(stream)

    # The transcription can arrive before the commit acknowledgement or after the model response.
    results = {}
    deltas = {}
    committed_id = None
    transcript = ""
    response = None
    done_event = None
    try:
        while response is None or not transcript:
            event = stream.receive()
            kind = event.get("type")
            if kind == "error":
                _event_error(event.get("error"))

            item_id = event.get("item_id")
            first_commit = kind == "input_audio_buffer.committed" and committed_id is None
            if first_commit:
                if not isinstance(item_id, str) or not item_id:
                    raise APIError("OpenAI did not acknowledge the voice recording.")
                committed_id = item_id
            elif isinstance(item_id, str) and kind == "conversation.item.input_audio_transcription.delta":
                scores = event.get("logprobs")
                if isinstance(scores, list):
                    deltas.setdefault(item_id, []).extend(scores)
            elif isinstance(item_id, str) and kind in (
                    "conversation.item.input_audio_transcription.completed",
                    "conversation.item.input_audio_transcription.failed"):
                results[item_id] = event
            elif kind == "response.done" and done_event is None and (eager or committed_id is not None):
                done_event = event
                if eager:
                    LOG.info("stage=live_voice commit_to_decision_ms=%d",
                             round((time.monotonic() - started) * 1000))

            if committed_id is not None and committed_id in results:
                recognition = results.pop(committed_id)
                if recognition["type"].endswith(".failed"):
                    _event_error(recognition.get("error"), transcription=True)
                words = recognition.get("transcript")
                transcript = words.strip() if isinstance(words, str) else ""
                scores = recognition.get("logprobs") or deltas.pop(committed_id, [])
                if eager:
                    LOG.info("stage=live_voice commit_to_transcript_ms=%d",
                             round((time.monotonic() - started) * 1000))
                if not transcript:
                    raise _UncertainRecognition("transcript_empty")
                if _uncertain(transcript, scores):
                    raise _UncertainRecognition("transcript_low_confidence", transcript)

            if committed_id is not None and done_event is not None and response is None:
                response = _parse_response(done_event.get("response"))

            if first_commit and not eager:
                _request_voice_response(stream)
    except (RealtimeError, OSError, EOFError) as error:
        if isinstance(error, TimeoutError) and response is not None and not transcript:
            raise _UncertainRecognition("transcript_timeout") from None
        failure = _connection_error(error)
        if isinstance(failure, _RetryableVoiceError):
            failure.transcript = transcript
        raise failure from None
    except _RetryableVoiceError as error:
        error.transcript = transcript
        raise
    return response, transcript, False


@contextmanager
def _voice_errors():
    try:
        yield
    except (RealtimeError, OSError, EOFError) as error:
        raise _connection_error(error) from None
    except (ValueError, TypeError, KeyError, AttributeError, struct.error):
        raise APIError("Could not receive an OpenAI voice response.") from None


def _voice_attempt(key, model, timeout, pcm, context, image):
    with _voice_errors():
        with RealtimeSocket(key, model, timeout) as stream:
            _start_voice_session(stream)
            _send_context(stream, context, image)
            _send_pcm(stream, pcm)
            return _commit_voice(stream)


def _attempt_turn(context, timeout, deadline, run_attempt):
    earlier = ""
    recognition_issue = False
    last_error = None
    for attempt in (1, 2):
        started = time.monotonic()
        remaining = deadline - started
        if remaining <= 0 or attempt == 2 and remaining < min(MIN_RETRY_SECONDS, timeout):
            break
        reason = "internal_error"
        try:
            result = run_attempt(attempt, min(timeout, ATTEMPT_SECONDS, remaining))
        except (_UncertainRecognition, _RetryableVoiceError) as error:
            reason = error.reason
            if isinstance(error, _UncertainRecognition):
                recognition_issue = True
            if error.transcript and not earlier:
                earlier = error.transcript
            last_error = error
        except APIError as error:
            reason = "upstream_blocked" if error.blocked else "upstream_rejected"
            raise
        else:
            if _reference_conflict(earlier, result[1], assembly="robot_assembly" in context):
                reason = "transcript_reference_conflict"
                return _fallback(context), "", True
            reason = "ok"
            return result
        finally:
            LOG.info("voice_attempt attempt=%d reason=%s elapsed_ms=%d",
                     attempt, reason, round((time.monotonic() - started) * 1000))

    if recognition_issue:
        return _fallback(context), earlier, True
    if last_error is None:
        last_error = APIError("OpenAI voice timed out.")
    raise last_error


def _validate_voice_config(key, model, timeout):
    if not isinstance(key, str) or not key or not key.isascii() or any(ch.isspace() for ch in key):
        raise APIError("The OpenAI API key is missing or invalid.", blocked=True)
    if (not isinstance(model, str) or not model.strip()
            or type(timeout) not in (int, float) or not 0 < timeout < float("inf")):
        raise APIError("The voice configuration is invalid.")


def _validate_context(context):
    if not isinstance(context, dict):
        raise APIError("The lesson context is invalid.")
    try:
        if len(json.dumps(context).encode("utf-8")) > MAX_CONTEXT_BYTES:
            raise APIError("The lesson context is too large.")
    except (ValueError, TypeError):
        raise APIError("The lesson context is invalid.") from None


def _validate_image(image):
    if image is not None and (not isinstance(image, bytes) or len(image) > MAX_IMAGE_BYTES
                              or not image.startswith(b"\x89PNG\r\n\x1a\n")):
        raise APIError("The lesson slide image must be PNG.")


class LiveVoice:
    """Keep a single manual Realtime turn open while the teacher records."""

    def __init__(self, key, model, timeout, on_success):
        _validate_voice_config(key, model, timeout)
        self._key = key
        self._model = model
        self._timeout = timeout
        self._on_success = on_success
        self._connection = _LiveConnection()
        self._pcm = bytearray()
        self._first_error = None
        started = time.monotonic()
        try:
            with _voice_errors():
                self._open(min(LIVE_SETUP_SECONDS, timeout))
        except _RetryableVoiceError as error:
            self._connection.disconnect()
            self._first_error = error.with_traceback(None)
        except APIError:
            self.close()
            raise
        finally:
            LOG.info("stage=live_voice setup_ms=%d", round((time.monotonic() - started) * 1000))

    def _open(self, timeout):
        stream = self._connection.open(lambda: RealtimeSocket(self._key, self._model, timeout))
        _start_voice_session(stream)
        return stream

    def append(self, pcm):
        audio = self._pcm
        if audio is None:
            raise APIError("The live voice session is closed or already committed.")
        if not isinstance(pcm, bytes) or len(pcm) % 2:
            raise APIError("The live voice recording must be mono PCM16 at 24 kHz.")
        if len(audio) + len(pcm) > MAX_LIVE_PCM_BYTES:
            raise APIError("The live voice recording exceeded the duration limit.")
        audio.extend(pcm)
        stream = self._connection.get()
        if stream is None:
            return
        try:
            with _voice_errors():
                stream.deadline = time.monotonic() + min(self._timeout, LIVE_APPEND_SECONDS)
                _send_pcm(stream, pcm)
        except _RetryableVoiceError as error:
            self._connection.disconnect()
            self._first_error = error.with_traceback(None)
        except APIError:
            self.close()
            raise

    def finish(self, context, image=None):
        audio = self._pcm
        if audio is None:
            raise APIError("The live voice session is closed or already committed.")
        self._pcm = None
        try:
            _validate_context(context)
            _validate_image(image)
            if len(audio) < MIN_LIVE_PCM_BYTES or not any(audio):
                result = _fallback(context), "", True
            else:
                result = self._finish(context, bytes(audio), image)
            self._connection.get()
            self._on_success()
            return result
        finally:
            self.close()

    def _finish(self, context, pcm, image):
        started = time.monotonic()
        deadline = started + min(self._timeout, MAX_VOICE_SECONDS)

        def attempt(number, seconds):
            with _voice_errors():
                try:
                    stream = self._connection.get()
                    if number == 1:
                        error, self._first_error = self._first_error, None
                        if error is not None:
                            raise error
                        stream.deadline = time.monotonic() + min(seconds, LIVE_FIRST_DECISION_SECONDS)
                    else:
                        stream = self._open(seconds)
                        _send_pcm(stream, pcm)
                    _send_context(stream, context, image)
                    result = _commit_voice(stream, eager=True)
                    self._connection.get()
                    return result
                finally:
                    self._connection.disconnect()

        return _await_voice(started, deadline,
                            lambda: _attempt_turn(context, self._timeout, deadline, attempt))

    def close(self):
        self._pcm = None
        self._connection.close()
        self._first_error = None


def coordinate_voice(key, wav_bytes, context, image=None,
                     model="gpt-realtime-2.1-mini", timeout=24):
    _validate_voice_config(key, model, timeout)
    _validate_context(context)
    _validate_image(image)
    started = time.monotonic()
    deadline = started + min(timeout, MAX_VOICE_SECONDS / 2) * 2
    pcm = _pcm_24k(wav_bytes)
    if not any(pcm):
        LOG.info("voice_attempt attempt=0 reason=silent_audio elapsed_ms=%d",
                 round((time.monotonic() - started) * 1000))
        return _fallback(context), "", True

    def attempt(_, remaining):
        return _voice_attempt(key, model, remaining, pcm, context, image)

    return _await_voice(started, deadline,
                        lambda: _attempt_turn(context, timeout, deadline, attempt))


def _await_voice(started, deadline, coordinate):
    # DNS and buffered reads can outlast the socket's timeout.
    finished = Queue(maxsize=1)

    def run():
        try:
            result = coordinate()
        except Exception as error:
            finished.put((None, error))
        else:
            finished.put((result, None))

    Thread(target=run, daemon=True).start()
    try:
        result, error = finished.get(timeout=max(0, deadline - time.monotonic()))
    except Empty:
        LOG.info("voice_deadline reason=timeout elapsed_ms=%d",
                 round((time.monotonic() - started) * 1000))
        raise APIError("OpenAI voice timed out.") from None
    if error is not None:
        raise error
    return result
