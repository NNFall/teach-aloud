"""Delivery checks for live PCM and two-pupil lesson requests. No external API."""
import base64
import http.client
import json
import sys
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

import openai_client
from dialogue import addressed_pupil, turn_result
from openai_client import APIError, OpenAIClient
from server import Lesson, LessonServer


class StreamFixture:
    def __init__(self):
        self.sent = []
        self.pending = [
            {"type": "session.updated"},
            {"type": "response.output_audio_transcript.delta", "delta": "Which"},
            {"type": "response.output_audio.delta", "delta": base64.b64encode(b"\x04\x01" * 2200).decode()},
            {"type": "response.output_audio_transcript.delta", "delta": " one?"},
            {"type": "response.output_audio.delta", "delta": "BgI="},
            {"type": "response.output_audio_transcript.done", "transcript": "Which one?"},
            {"type": "response.done", "response": {"status": "completed"}},
        ]

    def send(self, data):
        self.sent.append(data)

    def receive(self):
        return self.pending.pop(0)


class Tests(unittest.TestCase):
    def test_invalid_plan_gets_one_new_proposal_before_execution(self):
        class API:
            calls = 0

            def structured_response(self, name, instructions, schema, user_text, image):
                self.calls += 1
                return {"actor": "max", "speech": "Okay.", "actions": [
                    {"verb": "take", "object": "blue_box", "target": "shelf" if self.calls == 1 else ""},
                    {"verb": "place", "object": "blue_box", "target": "teacher_desk"}]}

        api = API()
        body = {"text": "Max, take the blue box and put it on my desk.", "context": {
            "items": ["blue_box", "red_box"], "targets": ["teacher_desk"]}}
        result = Lesson(api).turn(body)
        self.assertEqual(api.calls, 2)
        self.assertEqual([step["verb"] for step in result["actions"]], ["take", "place"])
        body["context"]["targets"] = []
        self.assertFalse(Lesson(api).turn(body)["actions"])
        self.assertEqual(api.calls, 4)

    def test_describing_an_action_does_not_authorize_a_pupil_to_copy_it(self):
        scene = {"active_student": "leo", "items": ["blue_box", "red_box"],
                 "targets": ["teacher_desk"]}
        data = {"actor": "leo", "speech": "Okay.", "actions": [
            {"verb": "take", "object": "blue_box", "target": ""},
            {"verb": "place", "object": "blue_box", "target": "teacher_desk"}]}
        for line in ("Um, I I put box on the table.", "Leo, I put the blue box on my desk.",
                     "I'm taking the blue box.", "I have just moved the box."):
            self.assertFalse(turn_result(data, line, scene)["actions"], line)
        for instruction in ("Please take the blue box.", "I put it there. Can you take the blue box?",
                            "I put it there. Take the blue box."):
            self.assertEqual(turn_result(data, instruction, scene)["actions"], data["actions"])

    def test_pupil_leaves_an_unrequested_correction_to_the_coach(self):
        for original, reply, expected in (
                ("I has a question today.", "I have a question today.", "What's your question?"),
                ("This box are blue.", "This box is blue.", "I see."),
                ("I have a question.", "I have an answer.", "I have an answer."),
                ("What do we use?", "We use a wheel.", "We use a wheel.")):
            actual = turn_result({"actor": "leo", "speech": reply, "actions": []}, original, {})
            self.assertEqual(actual["speech"], expected)

    def test_selection_does_not_follow_model_or_names_in_history(self):
        scene = {"active_student": "leo", "history": [{"role": "student", "actor": "max", "text": "Hi!"}]}
        for phrase in ("Hi everyone.", "Is Max ready?", "Max is by the desk.", "Leo and Max, please listen."):
            with self.subTest(phrase=phrase):
                result = turn_result({"actor": "max", "speech": "I'm ready.", "actions": []}, phrase, scene)
                self.assertEqual(result["actor"], "leo")
        for phrase in ("Max, are you ready?", "Hey Max!", "Hello, Max.", "Are you ready, Max?"):
            self.assertEqual(addressed_pupil(phrase, scene), "max")

    def test_q_always_asks_a_question_as_selected_pupil_without_actions(self):
        class API:
            @staticmethod
            def structured_response(name, instructions, schema, user_text, image):
                self.assertEqual(name, "student_question")
                self.assertEqual(set(schema["properties"]), {"question"})
                return {"question": "Okay.", "actions": [{"verb": "stand"}], "actor": "max"}

        result = Lesson(API()).turn({"text": "Ask a question.", "context": {
            "active_student": "leo", "request_kind": "student_question"}})
        self.assertTrue(result["speech"].endswith("?"))
        self.assertEqual((result["actor"], result["actions"]), ("leo", []))

    def test_pcm_streams_before_the_final_transcript_at_requested_speed(self):
        for actor, voice, speed in (("leo", "echo", 0.95), ("max", "ballad", 1.4)):
            stream = StreamFixture()
            chunks = []
            remaining = []

            def emit(pcm):
                remaining.append(len(stream.pending))
                chunks.append(pcm)

            OpenAIClient()._speak_in_session(stream, "Which one?", actor, speed, emit)
            self.assertGreater(remaining[0], 0)
            self.assertEqual(b"".join(chunks), b"\x04\x01" * 2200 + b"\x06\x02")
            output = stream.sent[0]["session"]["audio"]["output"]
            self.assertEqual((output["voice"], output["speed"]), (voice, speed))

    def test_wrong_speech_prefix_is_never_played(self):
        stream = StreamFixture()
        stream.pending[1]["delta"] = "Sure,"
        chunks = []
        with self.assertRaises(APIError):
            OpenAIClient()._speak_in_session(stream, "Which one?", "leo", 1.0, chunks.append)
        self.assertFalse(chunks)

    @patch.object(openai_client.time, "sleep", return_value=None)
    def test_one_pre_audio_retry_but_never_retry_partial_or_blocked(self, _sleep):
        api = OpenAIClient()
        api._key = "fixture"
        with patch.object(api, "_speak_once", side_effect=[APIError("timeout", retryable=True), b"ok"]) as call:
            self.assertEqual(api.speak("Hi!", "max", 1.0), b"ok")
            self.assertEqual(call.call_count, 2)

        def partial(*args):
            args[-1](b"\x11\x33")
            raise APIError("disconnected", retryable=True)

        for fail in (partial, APIError("access", blocked=True, retryable=True)):
            with patch.object(api, "_speak_once", side_effect=fail) as call:
                with self.assertRaises(APIError):
                    api.speak("Hi!", "max", 1.0, lambda _pcm: None)
                self.assertEqual(call.call_count, 1)

    def test_line_feedback_is_private_and_does_not_wait_for_pupils_or_hints(self):
        class API:
            has_key = True
            successes = 0

            def structured_response(self, name, instructions, schema, user_text):
                if name != "coach_line":
                    raise AssertionError(name)
                self.successes += 1
                return {"original": "This box are blue.", "correction": "This box is blue.",
                        "advice": "У коробки единственное число."}

        with LessonServer(0, "test-only", API()) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            connection = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=3)
            try:
                self.assertTrue(server.health()["line_feedback"])
                with server.cloud_slot, server.coach_slot:
                    connection.request("POST", "/coach", json.dumps({
                        "mode": "line", "text": "This box are blue.", "scene": {}, "turns": [],
                        "lesson": "Describe a box.",
                    }), {"Content-Type": "application/json", "X-Leo-Token": "test-only"})
                    response = connection.getresponse()
                    self.assertEqual(response.status, 200)
                    result = json.loads(response.read())
                    self.assertEqual(result["correction"], "This box is blue.")
                    self.assertTrue(result["changed"])
                    self.assertEqual(result["source"], "cloud")
                    self.assertFalse({"actor", "actions", "speech"} & result.keys())
            finally:
                connection.close()
                server.shutdown()
                worker.join(3)

    def test_http_first_packet_is_visible_before_server_finishes(self):
        release = threading.Event()

        class API:
            has_key = True
            successes = 0

            def speak(self, text, actor, speed, on_audio):
                on_audio(b"\x11\x22" * 2400)
                if not release.wait(5):
                    raise AssertionError("stream was buffered")
                on_audio(b"\x33\x44")
                self.successes += 1

        with LessonServer(0, "test-only", API()) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            connection = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=3)
            try:
                connection.request("POST", "/speak", json.dumps({
                    "text": "Hi.", "actor": "max", "speed": 0.95, "stream": True
                }), {"Content-Type": "application/json", "X-Leo-Token": "test-only"})
                response = connection.getresponse()
                self.assertEqual(response.status, 200)
                self.assertTrue(response.chunked)
                self.assertEqual(response.headers.get("X-Accel-Buffering"), "no")
                self.assertEqual(json.loads(response.readline()), {"type": "start", "source": "cloud", "rate": 24000})
                self.assertEqual(base64.b64decode(json.loads(response.readline())["delta"]), b"\x11\x22" * 2400)
                release.set()
                self.assertEqual([json.loads(r)["type"] for r in response.read().splitlines()], ["audio", "done"])
            finally:
                release.set()
                connection.close()
                server.shutdown()
                worker.join(3)


if __name__ == "__main__":
    unittest.main()
