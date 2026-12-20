import argparse
import base64
import binascii
import hmac
import http.server
import io
import json
import math
import os
import struct
import threading
import wave

from dialogue import (ACTORS, SLIDE_INSTRUCTIONS, SLIDE_SCHEMA, TURN_INSTRUCTIONS,
                      TURN_SCHEMA, one_phrase, turn_result, unrecognized_result)
from openai_client import APIError, OpenAIClient


LOCAL_HOST = "127.0.0.1"
MAX_REQUEST = 8 * 1024 * 1024
MAX_CONTEXT = 32 * 1024
MAX_IMAGE = 3 * 1024 * 1024
MAX_AUDIO = 30 * 48000 * 2 * 2 + 4096
MAX_INPUT_CHARS = 1000
MAX_AUDIO_SECONDS = 30


class RequestError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.status = status


def invalid_json_number(_):
    raise ValueError("Invalid JSON number")


def decode_base64(value, label, maximum):
    if not isinstance(value, str) or not value:
        raise RequestError(f"{label} must be a non-empty base64 string.")
    if len(value) > (maximum + 2) // 3 * 4:
        raise RequestError(f"{label} exceeds the size limit.", 413)
    try:
        raw = base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        raise RequestError(f"{label} contains invalid base64.") from None
    if len(raw) > maximum:
        raise RequestError(f"{label} exceeds the size limit.", 413)
    return raw


def read_png(value):
    image = decode_base64(value, "Image", MAX_IMAGE)
    if len(image) < 33 or not image.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
        raise RequestError("The slide image must be PNG.")
    width, height = struct.unpack_from("!II", image, 16)
    if not 1 <= width <= 8192 or not 1 <= height <= 8192:
        raise RequestError("PNG dimensions must be at most 8192 by 8192 pixels.", 413)
    return image


def read_audio(value):
    audio = decode_base64(value, "Audio", MAX_AUDIO)
    try:
        with wave.open(io.BytesIO(audio), "rb") as stream:
            rate, frames = stream.getframerate(), stream.getnframes()
            channels = stream.getnchannels()
            if stream.getsampwidth() != 2 or channels not in (1, 2) or not 8000 <= rate <= 48000:
                raise RequestError("Use mono or stereo WAV PCM16 at 8–48 kHz.")
            if not frames:
                raise RequestError("The WAV recording is empty.")
            if frames / rate > MAX_AUDIO_SECONDS:
                raise RequestError("Audio exceeds 30 seconds.", 413)
            data = stream.readframes(frames)
            if len(data) != frames * channels * 2:
                raise RequestError("The WAV audio is incomplete.")
    except (EOFError, wave.Error, struct.error):
        raise RequestError("The audio recording must be WAV PCM16.") from None
    return audio


class Lesson:
    def __init__(self, api):
        self.api = api

    def turn(self, body):
        context = body.get("context")
        if not isinstance(context, dict):
            raise RequestError("Context must be a JSON object.")
        if len(json.dumps(context)) > MAX_CONTEXT:
            raise RequestError("Context exceeds the size limit.", 413)
        if ("audio" in body) == ("text" in body):
            raise RequestError("Send one input field: text or audio.")
        image = read_png(body["slide_image"]) if "slide_image" in body else None
        if "text" in body:
            transcript = body["text"]
            if not isinstance(transcript, str) or len(transcript) > MAX_INPUT_CHARS:
                raise RequestError(f"Text must be a string of up to {MAX_INPUT_CHARS} characters.")
            transcript = transcript.strip()
            if not transcript and not context.get("event"):
                raise RequestError("Enter a phrase or provide a game event.")
        else:
            wav_bytes = read_audio(body["audio"])
            data, transcript, uncertain = self.api.voice_turn(wav_bytes, context, image)
            if uncertain or not transcript or len(transcript) > MAX_INPUT_CHARS:
                return unrecognized_result(transcript[:MAX_INPUT_CHARS], context)
            return turn_result(data, transcript, context)
        model_input = json.dumps({"teacher_text": transcript, "scene": context}, ensure_ascii=False)
        data = self.api.structured_response("pupil_turn", TURN_INSTRUCTIONS,
                                            TURN_SCHEMA, model_input, image)
        return turn_result(data, transcript, context)

    def speak(self, body):
        text, actor, speed = body.get("text"), body.get("actor"), body.get("speed", 0.7)
        phrase = one_phrase(text, "")
        if not phrase or phrase != " ".join(text.split()):
            raise RequestError("Provide one short phrase of at most 12 words.")
        if actor not in ACTORS:
            raise RequestError("Actor must be leo or max.")
        if type(speed) not in (int, float) or not math.isfinite(speed) or not 0.25 <= speed <= 1.5:
            raise RequestError("Speed must be between 0.25 and 1.5.")
        audio = self.api.speak(phrase, actor, speed)
        return {"ok": True, "audio": base64.b64encode(audio).decode("ascii")}

    def slide(self, body):
        image = read_png(body.get("image"))
        data = self.api.structured_response("slide_note", SLIDE_INSTRUCTIONS, SLIDE_SCHEMA,
                                            "Describe this slide and ask one question.", image,
                                            detail="auto")
        description = data.get("description")
        if not isinstance(description, str) or not description.strip() or len(description) > 400:
            raise APIError("OpenAI returned an invalid slide description.")
        question = one_phrase(data.get("question"), "")
        if not question.endswith("?"):
            question = "What can we learn from this slide?"
        return {"ok": True, "description": description.strip(), "question": question}


class LessonServer(http.server.ThreadingHTTPServer):
    # On Linux a just-closed HTTPS proxy connection can outlive a service
    # restart in TIME_WAIT. Keep exclusive binding on Windows.
    allow_reuse_address = os.name == "posix"
    daemon_threads = True

    def __init__(self, port, session_token, api):
        self.session_token = session_token.encode("ascii")
        self.api = api
        self.lesson = Lesson(api)
        self.cloud_status = "unchecked" if api.has_key else "no_key"
        self.blocked = not api.has_key
        self.cloud_error = "" if api.has_key else "OPENAI_API_KEY отсутствует в окружении приложения."
        self.operations = {
            "/turn": self.lesson.turn,
            "/speak": self.lesson.speak,
            "/slide": self.lesson.slide,
        }
        self.cloud_slot = threading.Lock()
        super().__init__((LOCAL_HOST, port), LessonHandler)

    def health(self):
        return {"ok": True, "has_key": self.api.has_key, "mode": "cloud",
                "cloud_status": self.cloud_status, "source": "cloud",
                "blocked": self.blocked, "error": self.cloud_error}

    def invoke(self, operation, body):
        if self.blocked:
            raise APIError(self.cloud_error, blocked=True)
        before = getattr(self.api, "successes", 0)
        try:
            result = operation(body)
        except APIError as error:
            self.cloud_status = "unavailable"
            self.cloud_error = str(error)
            self.blocked = error.blocked
            raise
        if getattr(self.api, "successes", 0) > before:
            self.cloud_status = "available"
            self.cloud_error = ""
        return {**result, "source": "cloud"}

    def handle_error(self, request, client_address):
        # Never include app input, headers, or upstream exceptions in a traceback.
        return


class LessonHandler(http.server.BaseHTTPRequestHandler):
    timeout = 8
    server_version = "TeachAloud"
    sys_version = ""

    def log_message(self, *_):
        return

    def _reply(self, status, result):
        encoded = json.dumps(result, ensure_ascii=True, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            self.wfile.write(encoded)
        except OSError:
            pass

    def _error(self, status, message):
        self._reply(status, {"ok": False, "error": message})

    def _authorized(self):
        if self.client_address[0] != LOCAL_HOST or "Origin" in self.headers:
            self._error(403, "Only the local game may use this service.")
            return False
        tokens = self.headers.get_all("X-Leo-Token") or []
        if len(tokens) != 1 or not hmac.compare_digest(tokens[0].encode("latin-1"),
                                                      self.server.session_token):
            self._error(401, "A valid game session token is required.")
            return False
        return True

    def do_GET(self):
        if not self._authorized():
            return
        if self.path == "/health":
            self._reply(200, self.server.health())
        else:
            self._error(404, "Unknown endpoint.")

    def _body(self):
        if self.headers.get_content_type() != "application/json":
            raise RequestError("Use an application/json body.", 415)
        lengths = self.headers.get_all("Content-Length") or []
        if len(lengths) != 1 or not lengths[0].isascii() or not lengths[0].isdigit():
            raise RequestError("A valid Content-Length header is required.", 411)
        if len(lengths[0]) > 10 or int(lengths[0]) > MAX_REQUEST:
            raise RequestError("Request exceeds the size limit.", 413)
        if "Transfer-Encoding" in self.headers:
            raise RequestError("Send a fixed-length JSON body.")
        try:
            length = int(lengths[0])
            raw = self.rfile.read(length)
            if len(raw) != length:
                raise RequestError("Incomplete request JSON.")
            body = json.loads(raw.decode("utf-8"), parse_constant=invalid_json_number)
        except TimeoutError:
            raise RequestError("Request upload timed out.", 408) from None
        except (ValueError, RecursionError):
            raise RequestError("Invalid request JSON.") from None
        if not isinstance(body, dict):
            raise RequestError("The request body must be a JSON object.")
        return body

    def do_POST(self):
        if not self._authorized():
            return
        operation = self.server.operations.get(self.path)
        if operation is None:
            self._error(404, "Unknown endpoint.")
            return
        try:
            body = self._body()
            if not self.server.cloud_slot.acquire(blocking=False):
                raise RequestError("The game voice service is busy. Please try again.", 429)
            try:
                result = self.server.invoke(operation, body)
            finally:
                self.server.cloud_slot.release()
            self._reply(200, result)
        except RequestError as error:
            self._error(error.status, str(error))
        except APIError as error:
            self._error(502, str(error))
        except Exception:
            self._error(500, "The game voice service could not process the request.")


def main():
    parser = argparse.ArgumentParser(description="Teach Aloud voice and dialogue service")
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()
    if not 0 <= args.port <= 65535:
        parser.error("--port must be between 0 and 65535")
    token = os.environ.get("LEO_SESSION_TOKEN", "")
    if not token or len(token) > 256 or not token.isascii() or not token.isprintable():
        parser.exit(2, "LEO_SESSION_TOKEN must be set to a printable ASCII session token.\n")
    with LessonServer(args.port, token, OpenAIClient()) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
