import base64
import binascii
from contextlib import contextmanager
import http.client
import io
import json
import logging
import math
import os
import re
import socket
from threading import Lock
import time
import wave

from realtime import HOST, RealtimeError, RealtimeSocket


LOG = logging.getLogger("teach_aloud")
VOICES = {"leo": "echo", "max": "ballad"}
TTS_INSTRUCTIONS = (
    "You are doing a voice reading for a friendly young robotics student. "
    "Read the English line exactly as supplied. Use lively, clear, conversational "
    "speech at a normal pace. Use one smooth phrase with natural rhythm. Never "
    "answer the line, add a greeting or add extra words."
)
UPSTREAM_TIMEOUT = 24
MAX_UPSTREAM_BYTES = 1_000_000
TTS_SAMPLE_RATE = 24000
MAX_TTS_PCM_BYTES = 12 * TTS_SAMPLE_RATE * 2
SPEECH_SETUP_SECONDS = 6
SPEECH_TIMEOUT = 17


class APIError(Exception):
    def __init__(self, message, blocked=False, retryable=False):
        super().__init__(message)
        self.blocked = blocked
        self.retryable = retryable and not blocked


def status_message(feature, status, code=None):
    if code == "unsupported_country_region_territory":
        return "OpenAI API недоступен из текущего региона сервера (HTTP 403)."
    return {
        401: "OpenAI отклонил ключ API (HTTP 401).",
        403: "OpenAI отклонил запрос (HTTP 403). Проверьте доступ проекта и доступность API в регионе сервера.",
        404: f"Модель OpenAI для {feature} недоступна этому проекту (HTTP 404).",
        429: "Достигнут лимит запросов или квота OpenAI (HTTP 429).",
    }.get(status, f"OpenAI {feature} returned HTTP {status}.")


def pcm_to_wav(pcm):
    target = io.BytesIO()
    with wave.open(target, "wb") as stream:
        stream.setnchannels(1)
        stream.setsampwidth(2)
        stream.setframerate(TTS_SAMPLE_RATE)
        stream.writeframes(pcm)
    return target.getvalue()


def spoken_words(text):
    return re.findall(r"[^\W_]+", text.casefold().replace("’", "'").replace("'", ""))


def _close_socket(stream):
    raw_socket = getattr(stream, "socket", None)
    if raw_socket is not None:
        # Wake an active read before closing the socket's buffered reader.
        try:
            raw_socket.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
    try:
        stream.close()
    except OSError:
        pass


class _LiveConnection:
    """Own the socket for a live operation, including cancellation during I/O."""

    def __init__(self):
        self._lock = Lock()
        self._closed = False
        self._stream = None

    def get(self):
        with self._lock:
            if self._closed:
                raise APIError("The live session is closed.")
            return self._stream

    def open(self, connect):
        self.get()
        stream = connect()
        with self._lock:
            if not self._closed:
                self._stream = stream
                return stream
        _close_socket(stream)
        raise APIError("The live session is closed.")

    def _disconnect(self, closing):
        with self._lock:
            if closing:
                self._closed = True
            stream, self._stream = self._stream, None
        if stream is not None:
            _close_socket(stream)

    def disconnect(self):
        self._disconnect(False)

    def close(self):
        self._disconnect(True)


@contextmanager
def _speech_errors():
    try:
        yield
    except RealtimeError as error:
        message = status_message("speech", error.status) if error.status else str(error)
        raise APIError(message, blocked=error.status in (401, 403, 429),
                       retryable=not error.status or error.status in (408, 500, 502, 503, 504)) from None
    except TimeoutError:
        raise APIError("OpenAI speech timed out.", retryable=True) from None
    except (OSError, EOFError):
        raise APIError("Could not receive OpenAI speech.", retryable=True) from None
    except (UnicodeError, ValueError, KeyError):
        raise APIError("Could not decode OpenAI speech.") from None


class _PreparedSpeech:
    def __init__(self, client, key):
        self._client = client
        self._key = key
        self._connection = _LiveConnection()
        self._setup_error = None
        self._configured = None
        self._used = False
        started = time.monotonic()
        try:
            with _speech_errors():
                self._connect(SPEECH_SETUP_SECONDS)
        except APIError as error:
            if not error.retryable:
                self.close()
                raise
            self._setup_error = error.with_traceback(None)
        finally:
            LOG.info("stage=live_speech setup_ms=%d", round((time.monotonic() - started) * 1000))

    def _connect(self, timeout):
        return self._connection.open(lambda: RealtimeSocket(self._key, self._client.speech_model, timeout))

    def configure(self, actor, speed):
        """Only configure the empty session. Never send text or start a response."""
        stream = self._connection.get()
        if stream is None or self._used:
            return
        try:
            with _speech_errors():
                self._client._configure_speech_session(stream, actor, speed)
            self._configured = (stream, actor, speed)
        except APIError as error:
            # An unacknowledged update must never be reused, even if a late
            # session.updated arrives before the real speak request.
            self._connection.disconnect()
            if error.blocked:
                raise

    def speak(self, text, actor, speed, on_audio=None):
        if self._used:
            raise APIError("The live speech session was already used.")
        self._connection.get()
        self._used = True

        def attempt(emit):
            with _speech_errors():
                try:
                    stream = self._connection.get()
                    error, self._setup_error = self._setup_error, None
                    if error is not None:
                        raise error
                    if stream is None:
                        stream = self._connect(SPEECH_TIMEOUT)
                    else:
                        # The peer waited idly while the teacher was recording.
                        stream.deadline = time.monotonic() + SPEECH_TIMEOUT
                    configured = self._configured == (stream, actor, speed)
                    result = self._client._speak_in_session(stream, text, actor, speed, emit,
                                                            configured=configured)
                    self._connection.get()
                    self._client.successes += 1
                    return result
                finally:
                    self._configured = None
                    self._connection.disconnect()

        try:
            return self._client._speak_with_retry(attempt, on_audio)
        finally:
            self.close()

    def close(self):
        self._connection.close()
        self._configured = None
        self._setup_error = None


class OpenAIClient:
    def __init__(self):
        self._key = os.environ.get("OPENAI_API_KEY", "").strip()
        self.dialogue_model = os.environ.get("LEO_DIALOGUE_MODEL", "gpt-5.4-mini")
        self.speech_model = os.environ.get("LEO_TTS_MODEL", "gpt-realtime-2.1-mini")
        self.voice_model = os.environ.get("LEO_REALTIME_MODEL", "gpt-realtime-2.1-mini")
        self.successes = 0

    @property
    def has_key(self):
        return bool(self._key)

    def _checked_key(self):
        if not self.has_key:
            raise APIError("OPENAI_API_KEY is missing from this process.", blocked=True)
        if not self._key.isascii() or any(character.isspace() for character in self._key):
            raise APIError("OPENAI_API_KEY has an invalid format.", blocked=True)
        return self._key

    def _post(self, path, body, content_type, feature):
        for attempt in (1, 2):
            try:
                return self._post_once(path, body, content_type, feature)
            except APIError as error:
                if attempt == 2 or not error.retryable:
                    raise
                LOG.info("stage=dialogue retry=1 reason=temporary_error")
                time.sleep(0.25)

    def _post_once(self, path, body, content_type, feature):
        headers = {
            "Authorization": "Bearer " + self._checked_key(),
            "Content-Type": content_type,
            "Accept": "application/json",
        }
        connection = http.client.HTTPSConnection(HOST, timeout=16)
        try:
            connection.request("POST", path, body, headers)
            response = connection.getresponse()
            if response.status != 200:
                code = None
                if response.status == 403:
                    try:
                        code = json.loads(response.read(4096)).get("error", {}).get("code")
                    except (ValueError, AttributeError):
                        pass
                raise APIError(status_message(feature, response.status, code),
                               blocked=response.status in (401, 403, 429),
                               retryable=response.status in (408, 500, 502, 503, 504))
            payload = response.read(MAX_UPSTREAM_BYTES + 1)
        except TimeoutError:
            raise APIError(f"OpenAI {feature} timed out.", retryable=True) from None
        except (OSError, http.client.HTTPException):
            raise APIError(f"Could not connect to OpenAI for {feature}.", retryable=True) from None
        finally:
            connection.close()
        if len(payload) > MAX_UPSTREAM_BYTES:
            raise APIError(f"The OpenAI {feature} response exceeded the size limit.")
        try:
            result = json.loads(payload)
        except (ValueError, UnicodeError):
            raise APIError(f"OpenAI {feature} returned invalid JSON.") from None
        self.successes += 1
        return result

    def structured_response(self, name, instructions, schema, user_text, image=None, detail="low"):
        content = [{"type": "input_text", "text": user_text}]
        if image is not None:
            content.append({
                "type": "input_image",
                "image_url": "data:image/png;base64," + base64.b64encode(image).decode("ascii"),
                "detail": detail,
            })
        body = {
            "model": self.dialogue_model,
            "store": False,
            "max_output_tokens": 320,
            "instructions": instructions,
            "input": [{"role": "user", "content": content}],
            "text": {"format": {"type": "json_schema", "name": name, "strict": True,
                                "schema": schema}},
        }
        response = self._post("/v1/responses", json.dumps(body).encode("utf-8"),
                              "application/json", "dialogue")
        if not isinstance(response, dict) or response.get("status") != "completed":
            raise APIError("OpenAI did not complete the dialogue response.")
        for item in response.get("output", []):
            if item.get("type") == "message":
                for part in item.get("content", []):
                    if part.get("type") == "output_text":
                        try:
                            data = json.loads(part["text"])
                        except (KeyError, TypeError, ValueError):
                            raise APIError("OpenAI returned an invalid dialogue result.") from None
                        if isinstance(data, dict):
                            return data
        raise APIError("OpenAI did not return a dialogue result.")

    def voice_turn(self, wav_bytes, context, image=None):
        try:
            from realtime_voice import coordinate_voice
        except ImportError:
            raise APIError("The OpenAI Realtime dialogue module is unavailable.") from None
        result = coordinate_voice(self._checked_key(), wav_bytes, context, image,
                                  model=self.voice_model, timeout=UPSTREAM_TIMEOUT)
        self.successes += 1
        return result

    def begin_live_voice(self):
        try:
            from realtime_voice import LiveVoice
        except ImportError:
            raise APIError("The OpenAI Realtime dialogue module is unavailable.") from None
        return LiveVoice(self._checked_key(), self.voice_model, UPSTREAM_TIMEOUT,
                         on_success=self._record_live_voice)

    def _record_live_voice(self):
        self.successes += 1

    def prepare_live_speech(self):
        return _PreparedSpeech(self, self._checked_key())

    def speak(self, text, actor, speed, on_audio=None):
        key = self._checked_key()
        return self._speak_with_retry(
            lambda emit: self._speak_once(key, text, actor, speed, emit), on_audio)

    def _speak_with_retry(self, speak_once, on_audio):
        started = time.monotonic()
        sent = False

        def emit(delta):
            nonlocal sent
            if not sent:
                LOG.info("stage=speech first_audio_ms=%d", round((time.monotonic() - started) * 1000))
                sent = True
            on_audio(delta)

        for attempt in (1, 2):
            try:
                return speak_once(emit if on_audio else None)
            except APIError as error:
                # Never repeat a partial utterance, or retry a credentials/region refusal.
                if sent or attempt == 2 or not error.retryable:
                    raise
                LOG.info("stage=speech retry=1 reason=temporary_error")
                time.sleep(0.2)

    def _speak_once(self, key, text, actor, speed, on_audio):
        with _speech_errors():
            with RealtimeSocket(key, self.speech_model, SPEECH_TIMEOUT) as stream:
                result = self._speak_in_session(stream, text, actor, speed, on_audio)
                self.successes += 1
                return result

    def _configure_speech_session(self, stream, actor, speed):
        stream.send({
            "type": "session.update",
            "session": {
                "type": "realtime",
                "instructions": TTS_INSTRUCTIONS,
                "output_modalities": ["audio"],
                "max_output_tokens": 256,
                "audio": {"input": {"turn_detection": None},
                          "output": {"format": {"type": "audio/pcm", "rate": TTS_SAMPLE_RATE},
                                     "voice": VOICES[actor], "speed": speed}},
            },
        })
        while True:
            event = stream.receive()
            if event["type"] == "error":
                code = (event.get("error") or {}).get("code")
                blocked = code in ("invalid_api_key", "unsupported_country_region_territory",
                                   "insufficient_quota", "rate_limit_exceeded", "permission_denied")
                raise APIError("OpenAI rejected the speech session settings.", blocked=blocked)
            if event["type"] == "session.updated":
                output = event.get("session", {}).get("audio", {}).get("output", {})
                actual_speed = output.get("speed", speed)
                if (output.get("voice", VOICES[actor]) != VOICES[actor]
                        or type(actual_speed) not in (int, float)
                        or not math.isclose(actual_speed, speed, abs_tol=0.00001)):
                    raise APIError("OpenAI confirmed different speech settings.")
                return

    def _speak_in_session(self, stream, text, actor, speed, on_audio=None, *, configured=False):
        if not configured:
            self._configure_speech_session(stream, actor, speed)
        stream.send({
            "type": "conversation.item.create",
            "item": {"type": "message", "role": "user",
                     "content": [{"type": "input_text", "text": text}]},
        })
        stream.send({"type": "response.create", "response": {"output_modalities": ["audio"]}})
        pcm = bytearray()
        transcripts = []
        partial = ""
        sent_bytes = 0
        expected = "".join(spoken_words(text))
        while True:
            event = stream.receive()
            kind = event["type"]
            if kind == "error":
                retryable = event.get("error", {}).get("type") == "server_error"
                raise APIError("OpenAI rejected the speech request.", retryable=retryable)
            if kind == "response.output_audio_transcript.delta":
                partial += event.get("delta", "")
                if len(partial) > 1024 or not expected.startswith("".join(spoken_words(partial))):
                    raise APIError("OpenAI changed the requested speech text.", retryable=True)
            if kind == "response.output_audio.delta":
                try:
                    pcm.extend(base64.b64decode(event["delta"], validate=True))
                except binascii.Error:
                    raise APIError("OpenAI returned invalid speech audio.") from None
                if len(pcm) > MAX_TTS_PCM_BYTES:
                    raise APIError("OpenAI speech exceeded the duration limit.")
            if on_audio and partial and len(pcm) - sent_bytes >= 1920:
                # Emit whole PCM16 samples only. The client can play before response.done.
                stop = len(pcm) - len(pcm) % 2
                on_audio(bytes(pcm[sent_bytes:stop]))
                sent_bytes = stop
            if kind == "response.output_audio_transcript.done":
                transcripts.append(event.get("transcript", ""))
            if kind == "response.done":
                if event.get("response", {}).get("status") != "completed":
                    reason = event.get("response", {}).get("status_details") or {}
                    temporary = (reason.get("error") or {}).get("type") == "server_error"
                    raise APIError("OpenAI did not complete the speech response.", retryable=temporary)
                break
        if not pcm or len(pcm) % 2:
            raise APIError("OpenAI returned empty or invalid speech audio.", retryable=True)
        if spoken_words(" ".join(transcripts)) != spoken_words(text):
            raise APIError("OpenAI changed the requested speech text. Please try again.", retryable=True)
        if on_audio:
            if sent_bytes < len(pcm):
                on_audio(bytes(pcm[sent_bytes:]))
            return None
        return pcm_to_wav(pcm)
