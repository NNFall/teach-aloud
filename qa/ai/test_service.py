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

from dialogue import allowed_actions, one_phrase, turn_result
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
                      "visible_items": ["blue_box", "red_box"]}, {"id": "max", "holding": ""}],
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

    def test_typed_and_realtime_turns_reject_an_ambiguous_box(self):
        context = sample_context()
        transcript = "Leo, take the box."
        self.api.transcript = transcript
        audio = encoded(pcm_to_wav(b"\x88\x10\x78\xef" * 5000))
        for field in ({"text": transcript}, {"audio": audio}):
            with self.subTest(field=next(iter(field))):
                status, result = request(self.port, "/turn", {**field, "context": context})
                self.assertEqual(status, 200)
                self.assertEqual((result["speech"], result["actions"]), ("Which one?", []))
                self.assertFalse(result["uncertain"])

    def test_cloud_audio_goes_to_realtime_instead_of_file_transcription(self):
        context = sample_context()
        audio = pcm_to_wav(b"\x88\x10\x78\xef" * 5000)
        image = shape_image()

        def voice_turn(wav, scene, slide):
            self.api.calls.append(("realtime", wav, scene, slide))
            return ({"actor": "max", "speech": "It looks blue.", "actions": []},
                    "Max, what color is it?", False)

        self.api.voice_turn = voice_turn
        status, result = request(self.port, "/turn", {"audio": encoded(audio), "context": context,
                                                         "slide_image": encoded(image)})
        self.assertEqual(status, 200)
        self.assertEqual(result["source"], "cloud")
        self.assertEqual(result["actor"], "max")
        self.assertEqual(result["transcript"], "Max, what color is it?")
        self.assertEqual(self.api.calls, [("realtime", audio, context, image)])

    def test_speak_and_slide(self):
        status, result = request(self.port, "/speak", {"text": "Which one?", "actor": "max"})
        self.assertEqual(status, 200)
        with wave.open(io.BytesIO(base64.b64decode(result["audio"])), "rb") as audio:
            self.assertEqual((audio.getsampwidth(), audio.getnchannels(), audio.getframerate()),
                             (2, 1, 24000))
        status, result = request(self.port, "/slide", {"image": encoded(shape_image())})
        self.assertEqual(status, 200)
        self.assertTrue(result["question"].endswith("?"))
        self.assertEqual(self.api.calls[0], ("speak", "Which one?", "max", 1.0))
        self.assertEqual(self.api.calls[1][2], shape_image())

    def test_invalid_requests_never_reach_openai(self):
        self.assertEqual(request(self.port, "/turn", {"text": "Hi.", "audio": "AA==", "context": {}})[0],
                         400)
        self.assertEqual(request(self.port, "/turn", {"audio": "AA==", "context": {}})[0], 400)
        self.assertEqual(request(self.port, "/slide", {"image": "AA=="})[0], 400)
        self.assertEqual(request(self.port, "/speak", {"actor": "max", "text": "Hi. How are you?"})[0],
                         400)
        self.assertEqual(request(self.port, "/speak", {"actor": "max", "text": "Hi.", "speed": True})[0],
                         400)
        self.assertEqual(request(self.port, "/turn", {"text": "Hi.", "context": {"big": "a" * 40000}})[0],
                         413)
        self.assertFalse(self.api.calls)

    def test_only_cloud_game_routes_are_exposed(self):
        for path in ("/shutdown", "/mode", "/transcribe"):
            # Unknown routes reject POST before reading a body. Avoid racing
            # the close with a second TCP write for "{}" on Windows loopback.
            self.assertEqual(request(self.port, path, method="POST")[0], 404)
        self.assertEqual(request(self.port, "/health")[0], 200)
        self.assertEqual(self.api.calls, [])

    def test_provider_rejection_blocks_further_calls_in_this_process(self):
        self.api.fail = True
        payload = {"text": "Leo, take the blue box.", "context": sample_context()}
        for _ in range(2):
            status, result = request(self.port, "/turn", payload)
            self.assertEqual(status, 502)
            self.assertEqual(result, {"ok": False, "error": "Blocked cloud fixture", "blocked": True})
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


def model_turn(text, actions, context):
    return turn_result({"actor": "leo", "speech": "Okay.", "actions": actions}, text, context)


class TestAmbiguityChecks(unittest.TestCase):
    blue = {"verb": "take", "object": "blue_box", "target": ""}
    red = {"verb": "take", "object": "red_box", "target": ""}
    blue_to_desk = {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
    red_to_desk = {"verb": "place", "object": "red_box", "target": "teacher_desk"}

    def assert_plan(self, text, actions, context):
        result = model_turn(text, actions, context)
        self.assertEqual((result["speech"], result["actions"]), ("Okay.", actions))

    def assert_clarification(self, text, actions, context, question):
        result = model_turn(text, actions, context)
        self.assertEqual((result["speech"], result["actions"]), (question, []))

    def test_spoken_labels_resolve_to_unique_classroom_ids(self):
        context = sample_context()
        context["items"][0].update(label="blue box", aliases=["blue box", "blue one", "box"])
        context["items"][1].update(label="red box", aliases=["red box", "red one", "box"])
        context["targets"][0] = {"id": "teacher_desk", "label": "teacher's desk", "aliases": ["my desk"]}
        context["students"][1]["visible_items"] = ["cube", "motor"]
        for destination in ("teacher's desk", "my desk", "teacher_desk", "teacher’s desk"):
            proposed = [{"verb": "take", "object": "blue box", "target": ""},
                        {"verb": "place", "object": "Blue  Box", "target": destination}]
            result = turn_result({"actor": "max", "speech": "Okay.", "actions": proposed},
                                 "Max, take the blue box and put it on my desk.", context)
            self.assertEqual(result["actions"], [self.blue, self.blue_to_desk])
            self.assertEqual(result["actor"], "max")
            self.assertEqual(proposed[0]["object"], "blue box")
        self.assert_clarification("Take the blue box.", [dict(self.red, object="red one")],
                                  context, "Which one?")
        self.assert_clarification("Take the box.", [dict(self.blue, object="box")],
                                  context, "Which one?")

    def test_ambiguous_label_or_wrong_domain_rejects_the_whole_plan(self):
        context = sample_context()
        context["targets"] += [{"id": "table_1", "aliases": ["table"]},
                               {"id": "table_2", "aliases": ["table"]}]
        for target in ("table", "blue box", "unknown", "", None):
            self.assertEqual(allowed_actions([self.blue, dict(self.blue_to_desk, target=target)], context), [])
        self.assertEqual(allowed_actions([dict(self.blue, object="table 1")], context), [])
        self.assertEqual(allowed_actions([dict(self.blue, target="desk_1")], context), [])

    def test_named_box_preserves_correct_chain_and_rejects_wrong_one(self):
        text = "Leo, take the blue box and put it on my desk."
        context = sample_context()
        self.assert_plan(text, [self.blue, self.blue_to_desk], context)
        for actions in ([self.red, self.red_to_desk], [self.red, self.blue_to_desk]):
            with self.subTest(actions=actions):
                self.assert_clarification(text, actions, context, "Which one?")
        context["items"].append({"id": "cube", "holder": ""})
        self.assert_clarification("Take a blue box.", [{"verb": "take", "object": "cube", "target": ""}],
                                  context, "Which one?")

    def test_pointed_box_and_deictic_selected_box(self):
        for field, text in (("pointed", "Take the box."), ("selected", "Take this box.")):
            with self.subTest(field=field):
                context = {**sample_context(), field: {"id": "blue_box"}}
                self.assert_plan(text, [self.blue], context)
                self.assert_clarification(text, [self.red], context, "Which one?")
        context = {**sample_context(), "pointed": "blue_box"}
        self.assert_clarification("Take that box from the shelf.", [self.red], context, "Which one?")
        self.assert_plan("Take the box by the window.", [self.red], context)
        self.assert_clarification("Take the box.", [self.red],
                                  {**sample_context(), "selected": "blue_box"}, "Which one?")

    def test_generic_box_uses_only_relevant_history(self):
        context = sample_context()
        context["history"] = [{"actor": "leo", "text": "Hi there."},
                              {"actor": "max", "text": "The red box has screws."}]
        self.assert_clarification("Take the box and put it on my desk.",
                                  [self.red, self.red_to_desk], context, "Which one?")
        context["history"].append({"actor": "leo", "text": "The blue box is by the window."})
        context["pending"] = {"question": "Can I see it?", "request": "Look over here."}
        self.assert_plan("Take the box.", [self.blue], context)
        self.assert_clarification("Take the box.", [self.red], context, "Which one?")
        context["pending"] = {"question": "Which one?", "request": "Take the box."}
        self.assert_plan("The red one.", [self.red], context)
        self.assert_clarification("The red one.", [self.blue], context, "Which one?")

    def test_item_availability_possession_and_specific_instructions(self):
        context = sample_context()
        for text in ("Take my box.", "Take Max's box.", "Take the box by the window.",
                     "Take the box, on the teacher's desk.", "Take a box."):
            with self.subTest(text=text):
                self.assert_plan(text, [self.red], context)
        self.assert_plan("Take the blue box and then take the red box.", [self.blue, self.red], context)
        context["items"][1]["holder"] = "teacher"
        self.assert_plan("Take the box.", [self.blue], context)
        context["items"][0]["holder"] = "leo"
        self.assert_plan("Place the box, please.", [self.blue_to_desk], context)
        self.assert_clarification("Place the box, please.", [self.red_to_desk], context, "Which one?")

    def test_corner_needs_a_location_and_uses_pointing(self):
        context = sample_context()
        context["items"][0]["holder"] = "leo"
        text = "Put it in this corner."
        near = {"verb": "place", "object": "blue_box", "target": "corner_1"}
        far = {"verb": "place", "object": "blue_box", "target": "corner_2"}
        self.assert_clarification(text, [near], context, "Which corner?")
        self.assert_clarification(text, [self.blue_to_desk], context, "Which corner?")
        context["pointed"] = "corner_1"
        self.assert_plan(text, [near], context)
        self.assert_clarification(text, [far], context, "Which corner?")

    def test_corner_qualifiers_and_recent_references_preserve_the_plan(self):
        context = sample_context()
        context["targets"][3] = {"id": "corner_1", "label": "front left corner",
                                 "aliases": ["corner", "corner by the window"]}
        context["targets"][4] = {"id": "corner_2", "label": "back right corner"}
        near = {"verb": "place", "object": "blue_box", "target": "corner_1"}
        far = {"verb": "place", "object": "blue_box", "target": "corner_2"}
        self.assert_plan("Put it in the corner by the window.", [near], context)
        self.assert_clarification("Put it in the corner by the window.", [far], context, "Which corner?")
        self.assert_plan("Put it in my corner.", [far], context)
        self.assert_plan("Take the blue box in the back right corner and put it in the front left corner.",
                         [self.blue, near], context)
        context["history"] = [{"actor": "leo", "text": "Let's use the front left corner."}]
        self.assert_plan("Put it in this corner.", [near], context)

    def test_model_clarification_passes_through(self):
        result = turn_result({"actor": "leo", "speech": "Which box do you mean?", "actions": []},
                             "Take the box.", sample_context())
        self.assertEqual((result["speech"], result["actions"]), ("Which box do you mean?", []))


if __name__ == "__main__":
    unittest.main()
