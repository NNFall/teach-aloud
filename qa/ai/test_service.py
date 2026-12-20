import base64
import http.client
import io
import json
import struct
import sys
import threading
import unittest
import wave
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import allowed_actions, one_phrase
from openai_client import APIError, pcm_to_wav
from server import LessonServer


TOKEN = "local-test-session-token"


def shape_image():
    def chunk(name, data):
        body = name + data
        return struct.pack("!I", len(data)) + body + struct.pack("!I", zlib.crc32(body))

    image = bytearray()
    for y in range(128):
        image.append(0)
        for x in range(256):
            if 24 <= x < 104 and 24 <= y < 104:
                image.extend((0, 60, 230))
            elif 152 <= x < 232 and 24 <= y < 104:
                image.extend((230, 25, 30))
            else:
                image.extend((255, 255, 255))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack("!II5B", 256, 128, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(image)) + chunk(b"IEND", b""))


def encoded(data):
    return base64.b64encode(data).decode("ascii")


def request(port, path, body=None, token=TOKEN, headers=None, method=None, timeout=5):
    outgoing = dict(headers or {})
    if token is not None:
        outgoing["X-Leo-Token"] = token
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        outgoing["Content-Type"] = "application/json"
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        conn.request(method or ("GET" if body is None else "POST"), path, data, outgoing)
        response = conn.getresponse()
        return response.status, json.loads(response.read())
    finally:
        conn.close()


def sample_context():
    return {
        "active_student": "leo",
        "teacher_holding": "",
        "pointed": "",
        "selected": "",
        "students": [{"id": "leo", "holding": "", "position": "desk_1",
                      "visible_items": ["blue_box", "red_box"]}, {"id": "mia", "holding": ""}],
        "items": [{"id": "blue_box", "name": "blue box", "holder": "", "position": "shelf"},
                  {"id": "red_box", "name": "red box", "holder": "", "position": "shelf"}],
        "targets": ["teacher_desk", "desk_1", "shelf", "corner_1", "corner_2", "door", "teacher"],
        "slide": {"number": 1, "description": "There are two colorful squares."},
        "history": [],
    }


class FixtureAPI:
    has_key = True

    def __init__(self):
        self.calls = []
        self.transcript = "Leo, take the blue box."
        self.uncertain = False
        self.fail = False

    def structured_response(self, name, instructions, schema, text, image, detail="low"):
        self.calls.append((name, text, image))
        if self.fail:
            raise APIError("Blocked cloud fixture", blocked=True)
        if name == "slide_note":
            return {"description": "The slide shows two colored squares.",
                    "question": "What color is the square on the left?"}
        return {"actor": "leo", "speech": "I put it there.",
                "actions": [{"verb": "take", "object": "blue_box", "target": ""}]}

    def speak(self, text, actor, speed):
        self.calls.append(("speak", text, actor, speed))
        return pcm_to_wav(b"\x99\x01" * 8000)

    def voice_turn(self, audio, context, image):
        self.calls.append(("realtime", audio, context, image))
        return ({"actor": "leo", "speech": "Okay.",
                 "actions": [{"verb": "take", "object": "blue_box", "target": ""}]},
                self.transcript, self.uncertain)


class TestService(unittest.TestCase):
    def setUp(self):
        self.api = FixtureAPI()
        self.server = LessonServer(0, TOKEN, self.api)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(3)

    def test_auth_health_and_browser_rejection(self):
        status, health = request(self.port, "/health")
        self.assertEqual(status, 200)
        self.assertTrue(health["ok"] and health["has_key"])
        self.assertEqual((health["mode"], health["source"]), ("cloud", "cloud"))
        self.assertEqual(health["cloud_status"], "unchecked")
        self.assertEqual(request(self.port, "/health", token=None)[0], 401)
        self.assertEqual(request(self.port, "/turn", {}, token="wrong")[0], 401)
        self.assertEqual(request(self.port, "/health", headers={"Origin": "null"})[0], 403)
        self.assertEqual(request(self.port, "/slide", {}, token=None)[0], 401)
        self.assertEqual(self.api.calls, [])

    def test_text_safety_and_image_forwarding(self):
        text = "Leo, take the blue box."
        image = shape_image()
        status, response = request(self.port, "/turn", {"text": text, "context": sample_context(),
                                                         "slide_image": encoded(image)})
        self.assertEqual(status, 200)
        self.assertEqual(response, {"ok": True, "actor": "leo", "speech": "Okay.",
                                    "actions": [{"verb": "take", "object": "blue_box", "target": ""}],
                                    "transcript": text, "uncertain": False, "source": "cloud"})
        name, raw, forwarded = self.api.calls[0]
        self.assertEqual(name, "pupil_turn")
        self.assertEqual(json.loads(raw)["teacher_text"], text)
        self.assertEqual(forwarded, image)

    def test_audio_uncertainty_never_proposes_actions(self):
        audio = encoded(pcm_to_wav(b"\x88\x10\x78\xef" * 5000))
        self.api.uncertain = True
        status, result = request(self.port, "/turn", {"audio": audio, "context": sample_context()})
        self.assertEqual(status, 200)
        self.assertEqual(result["uncertain"], True)
        self.assertEqual(result["actions"], [])
        self.assertEqual(result["speech"], "Could you say that again?")
        self.assertEqual([call[0] for call in self.api.calls], ["realtime"])

    def test_cloud_audio_goes_to_realtime_instead_of_file_transcription(self):
        context = sample_context()
        audio = pcm_to_wav(b"\x88\x10\x78\xef" * 5000)
        image = shape_image()

        def voice_turn(wav, scene, slide):
            self.api.calls.append(("realtime", wav, scene, slide))
            return ({"actor": "mia", "speech": "It looks blue.", "actions": []},
                    "Mia, what color is it?", False)

        self.api.voice_turn = voice_turn
        status, result = request(self.port, "/turn", {"audio": encoded(audio), "context": context,
                                                         "slide_image": encoded(image)})
        self.assertEqual(status, 200)
        self.assertEqual(result["source"], "cloud")
        self.assertEqual(result["actor"], "mia")
        self.assertEqual(result["transcript"], "Mia, what color is it?")
        self.assertEqual(self.api.calls, [("realtime", audio, context, image)])

    def test_speak_and_slide(self):
        status, result = request(self.port, "/speak", {"text": "Which one?", "actor": "mia"})
        self.assertEqual(status, 200)
        with wave.open(io.BytesIO(base64.b64decode(result["audio"])), "rb") as audio:
            self.assertEqual((audio.getsampwidth(), audio.getnchannels(), audio.getframerate()),
                             (2, 1, 24000))
        status, result = request(self.port, "/slide", {"image": encoded(shape_image())})
        self.assertEqual(status, 200)
        self.assertTrue(result["question"].endswith("?"))
        self.assertEqual(self.api.calls[0], ("speak", "Which one?", "mia", 0.7))
        self.assertEqual(self.api.calls[1][2], shape_image())

    def test_invalid_requests_never_reach_openai(self):
        self.assertEqual(request(self.port, "/turn", {"text": "Hi.", "audio": "AA==", "context": {}})[0],
                         400)
        self.assertEqual(request(self.port, "/turn", {"audio": "AA==", "context": {}})[0], 400)
        self.assertEqual(request(self.port, "/slide", {"image": "AA=="})[0], 400)
        self.assertEqual(request(self.port, "/speak", {"actor": "mia", "text": "Hi. How are you?"})[0],
                         400)
        self.assertEqual(request(self.port, "/speak", {"actor": "mia", "text": "Hi.", "speed": True})[0],
                         400)
        self.assertEqual(request(self.port, "/turn", {"text": "Hi.", "context": {"big": "a" * 40000}})[0],
                         413)
        self.assertFalse(self.api.calls)

    def test_only_cloud_game_routes_are_exposed(self):
        for path in ("/shutdown", "/mode", "/transcribe"):
            self.assertEqual(request(self.port, path, {})[0], 404)
        self.assertEqual(request(self.port, "/health")[0], 200)
        self.assertEqual(self.api.calls, [])

    def test_provider_rejection_blocks_further_calls_in_this_process(self):
        self.api.fail = True
        payload = {"text": "Leo, take the blue box.", "context": sample_context()}
        for _ in range(2):
            status, result = request(self.port, "/turn", payload)
            self.assertEqual(status, 502)
            self.assertEqual(result, {"ok": False, "error": "Blocked cloud fixture"})
        self.assertEqual(len(self.api.calls), 1)
        health = request(self.port, "/health")[1]
        self.assertEqual(health["cloud_status"], "unavailable")
        self.assertTrue(health["blocked"])

    def test_missing_key_is_explicit(self):
        api = FixtureAPI()
        api.has_key = False
        with LessonServer(0, TOKEN, api) as server:
            health = server.health()
            self.assertEqual(health["cloud_status"], "no_key")
            self.assertTrue(health["blocked"])
            self.assertIn("OPENAI_API_KEY", health["error"])
            with self.assertRaises(APIError):
                server.invoke(server.lesson.turn, {"text": "Hi.", "context": {}})
            self.assertEqual(api.calls, [])

    def test_action_and_phrase_validation(self):
        invalid_action = {"verb": "place", "object": "blue_box", "target": "unknown_desk"}
        valid_action = {"verb": "take", "object": "blue_box", "target": ""}
        self.assertEqual(allowed_actions([valid_action, invalid_action], sample_context()), [])
        self.assertEqual(allowed_actions([valid_action], sample_context()), [valid_action])
        self.assertEqual(one_phrase("What is it? Can I see it?", "fallback"), "What is it?")


if __name__ == "__main__":
    unittest.main()
