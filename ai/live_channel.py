"""Authenticated, bounded push-to-talk transport. No microphone data on disk."""
import base64
import json
import logging
import socket
import threading
import time

from openai_client import APIError, VOICES

try:
    from websockets.datastructures import Headers
    from websockets.frames import Opcode
    from websockets.http11 import Request
    from websockets.protocol import State
    from websockets.server import ServerProtocol
except ImportError:
    ServerProtocol = None


LOG = logging.getLogger("teach_aloud.live")
MAX_FRAME = 16384
RATE = 24000
MAX_BYTES = 30 * RATE * 2
MAX_IDLE = 50
MAX_RECORD = 36
MAX_MESSAGE = 128 * 1024
MAX_SLIDE_COMMIT = 1024 * 1024


class InvalidTurn(Exception):
    pass


class Busy(Exception):
    pass


def available(api):
    return ServerProtocol is not None and callable(getattr(api, "begin_live_voice", None)) and callable(
        getattr(api, "prepare_live_speech", None))


class PreparedSpeech:
    """One disposable speech socket. Never shares teaching context or text."""

    def __init__(self, api, actor=None, speed=None):
        self._done = threading.Event()
        self._lock = threading.Lock()
        self._closed = False
        self._voice = None
        self._error = None
        threading.Thread(target=self._prepare, args=(api, actor, speed), daemon=True).start()

    def _prepare(self, api, actor, speed):
        try:
            voice = api.prepare_live_speech()
            with self._lock:
                if self._closed:
                    voice.close()
                    return
                # Publish before the blocking acknowledgement so cancel can interrupt it.
                self._voice = voice
            configure = getattr(voice, "configure", None)
            if (callable(configure) and isinstance(actor, str) and actor in VOICES
                    and type(speed) in (float, int) and 0.25 <= speed <= 1.5):
                configure(actor, speed)
        except APIError as error:
            self._error = error
        except Exception:
            self._error = APIError("Speech preparation failed.")
        finally:
            self._done.set()

    def speak(self, text, actor, speed, on_audio):
        if not self._done.wait(8):
            raise APIError("Speech preparation timed out.")
        if self._error:
            raise self._error
        with self._lock:
            voice = self._voice
        if voice is None:
            raise APIError("The live speech session is closed.")
        voice.speak(text, actor, speed, on_audio)

    def close(self):
        with self._lock:
            self._closed = True
            voice, self._voice = self._voice, None
        if voice is not None:
            voice.close()


class Connection:
    """Feed the authenticated HTTP upgrade to websockets' Sans-I/O protocol."""

    def __init__(self, handler, *, slides=False):
        self.handler = handler
        self.slides = slides
        limit = MAX_SLIDE_COMMIT if slides else MAX_MESSAGE
        self.protocol = ServerProtocol(max_size=limit, origins=[None])

    def flush(self):
        for chunk in self.protocol.data_to_send():
            if chunk:
                self.handler.wfile.write(chunk)
        self.handler.wfile.flush()

    def upgrade(self):
        # Exclude authentication and all unrelated headers from library logs.
        safe_headers = Headers((name, value) for name, value in self.handler.headers.items()
                               if name.lower() in ("host", "upgrade", "connection",
                                                   "sec-websocket-key", "sec-websocket-version"))
        self.protocol.receive_data(Request("/live", safe_headers).serialize())
        events = self.protocol.events_received()
        if len(events) != 1 or not isinstance(events[0], Request):
            return False
        response = self.protocol.accept(events[0])
        self.protocol.send_response(response)
        self.flush()
        return response.status_code == 101

    def send(self, data):
        if self.protocol.state is not State.OPEN:
            raise ConnectionError
        self.protocol.send_text(json.dumps(data, ensure_ascii=True, separators=(",", ":")).encode())
        self.flush()

    def frames(self):
        while self.protocol.state is State.OPEN:
            raw = self.handler.rfile.read1(65536)
            if not raw:
                return
            self.protocol.receive_data(raw)
            self.flush()
            for frame in self.protocol.events_received():
                if self.protocol.state is not State.OPEN or frame.opcode is Opcode.CLOSE:
                    return
                if frame.opcode in (Opcode.PING, Opcode.PONG):
                    continue
                # The native client sends one complete message per slice.
                if not frame.fin or frame.opcode not in (Opcode.BINARY, Opcode.TEXT):
                    raise InvalidTurn()
                if frame.opcode is Opcode.BINARY:
                    yield bytes(frame.data)
                else:
                    try:
                        event = json.loads(bytes(frame.data).decode("utf-8"))
                    except (ValueError, RecursionError):
                        raise InvalidTurn() from None
                    if not isinstance(event, dict):
                        raise InvalidTurn()
                    # Only a negotiated slide attachment increases the budget.
                    # Ordinary commands and the 32 KiB context stay bounded.
                    if len(frame.data) > MAX_MESSAGE:
                        image = event.get("slide_image")
                        if (not self.slides or event.get("type") != "commit"
                                or not isinstance(image, str) or len(frame.data) - len(image) > MAX_MESSAGE):
                            raise InvalidTurn()
                    yield event

    def close(self):
        if self.protocol.state is State.OPEN:
            self.protocol.send_close(1000)
            self.flush()


class LiveLesson:
    def __init__(self, server, send, read_png=None):
        self.server = server
        self.send = send
        self.read_png = read_png
        self.recording = None
        self.speech = None
        self.size = 0
        self.started = 0
        self.sent_audio = False
        self.held = False
        self.ready_at = 0

    def _acquire(self):
        if self.server.blocked:
            raise APIError(self.server.cloud_error, blocked=True)
        if not self.server.cloud_slot.acquire(timeout=0.25):
            raise Busy()
        self.held = True

    def _release(self):
        if self.held:
            self.held = False
            self.server.cloud_slot.release()

    def _close_mic(self):
        stream, self.recording = self.recording, None
        try:
            if stream is not None:
                stream.close()
        finally:
            self._release()

    def _close_speech(self):
        voice, self.speech = self.speech, None
        if voice is not None:
            voice.close()

    def close(self):
        try:
            self._close_mic()
        finally:
            self._close_speech()

    def timeout(self):
        if self.recording is None:
            return MAX_IDLE
        remaining = self.started + MAX_RECORD - time.monotonic()
        if remaining <= 0:
            raise InvalidTurn()
        return min(remaining, 12)

    def _begin(self, event):
        if self.recording is not None:
            raise InvalidTurn()
        self._close_speech()
        self._acquire()
        self.started = time.monotonic()
        self.size = 0
        self.speech = PreparedSpeech(self.server.api, event.get("actor"), event.get("speed"))
        self.recording = self.server.api.begin_live_voice()

    def _commit(self, event):
        if self.recording is None or self.size < RATE * 2 // 5:
            raise InvalidTurn()
        context = event.get("context")
        if not isinstance(context, dict) or len(json.dumps(context)) > 32768:
            raise InvalidTurn()
        image = None
        if "slide_image" in event:
            slide = context.get("slide")
            if self.read_png is None or not isinstance(slide, dict) or slide.get("active") is not True:
                raise InvalidTurn()
            image = self.read_png(event["slide_image"])
        started = time.monotonic()
        try:
            def complete(_):
                raw = self.recording.finish(context) if image is None else self.recording.finish(context, image)
                return self.server.lesson.voice_result(raw, context, image, started)
            result = self.server.invoke(complete, event)
        finally:
            self._close_mic()
        self.ready_at = time.monotonic()
        if result.get("uncertain"):
            self._close_speech()
        self.send({"type": "turn", "data": result})
        LOG.info("route=live_turn commit_to_turn_ms=%d audio_ms=%d status=%s",
                 (self.ready_at - started) * 1000, self.size * 500 // RATE,
                 "uncertain" if result.get("uncertain") else "ok")

    def _emit(self, pcm):
        if not self.sent_audio:
            self.sent_audio = True
            self.send({"type": "start", "source": "cloud", "rate": RATE})
        for i in range(0, len(pcm), 9600):
            self.send({"type": "audio", "delta": base64.b64encode(pcm[i:i+9600]).decode("ascii")})

    def _speak(self, event):
        if self.recording is not None:
            raise InvalidTurn()
        self._acquire()
        try:
            self.sent_audio = False
            def speak(body):
                return self.server.lesson.speak(body, on_audio=self._emit, prepared=self.speech)
            self.server.invoke(speak, event)
            if not self.sent_audio:
                raise APIError("No speech audio was received.")
            self.send({"type": "done"})
        finally:
            self._release()
            self._close_speech()

    def handle(self, event):
        if self.recording is not None and time.monotonic() - self.started > MAX_RECORD:
            raise InvalidTurn()
        if isinstance(event, bytes):
            self.size += len(event)
            if (self.recording is None or not event or len(event) % 2 or
                    len(event) > MAX_FRAME or self.size > MAX_BYTES):
                raise InvalidTurn()
            self.recording.append(event)
            return
        if self.recording is None and self.speech is not None and time.monotonic() - self.ready_at > 8:
            self._close_speech()
        kind = event.get("type")
        if kind == "ping":
            self.send({"type": "pong"})
        elif kind == "begin":
            self._begin(event)
        elif kind == "cancel":
            self.close()
        elif kind == "commit":
            self._commit(event)
        elif kind == "speak":
            self._speak(event)
        else:
            raise InvalidTurn()


def serve(handler, request_error, read_png=None):
    """The parent server already checked local origin and the session token."""
    handler.close_connection = True
    if not available(handler.server.api):
        handler._error(404, "Live voice is unavailable.")
        return
    if not handler.server.live_slots.acquire(blocking=False):
        handler._error(409, "Too many active voice connections.")
        return
    # Keep the original ready payload for legacy clients and unmodified HTTP handlers.
    if handler.headers.get_all("X-Teach-Aloud-Slide") != ["1"] or not callable(read_png):
        read_png = None
    connection = Connection(handler, slides=read_png is not None)
    lesson = LiveLesson(handler.server, connection.send, read_png)
    try:
        try:
            if not connection.upgrade():
                return
            ready = {"type": "ready", "rate": RATE}
            if read_png is not None:
                ready["slide_image"] = True
                ready["max_slide_commit_bytes"] = MAX_SLIDE_COMMIT
            connection.send(ready)
            handler.connection.settimeout(lesson.timeout())
            for event in connection.frames():
                lesson.handle(event)
                handler.connection.settimeout(lesson.timeout())
        except (InvalidTurn, request_error, ValueError, RecursionError):
            connection.send({"type": "error", "blocked": False, "code": 400,
                             "error": "Invalid live voice request."})
        except Busy:
            connection.send({"type": "error", "blocked": False, "code": 409,
                             "error": "The voice service is busy."})
        except APIError as error:
            if error.blocked:
                handler.server.cloud_status = "unavailable"
                handler.server.cloud_error = str(error)
                handler.server.blocked = True
            connection.send({"type": "error", "blocked": error.blocked, "code": 502,
                             "error": "Voice service unavailable."})
        except (ConnectionError, socket.timeout, OSError):
            return
        except Exception as error:
            LOG.warning("route=live result=error category=%s", type(error).__name__)
            connection.send({"type": "error", "blocked": False, "code": 500,
                             "error": "The live voice request failed."})
        connection.close()
    except OSError:
        pass
    finally:
        try:
            lesson.close()
        finally:
            handler.server.live_slots.release()
