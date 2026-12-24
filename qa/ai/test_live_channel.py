from __future__ import annotations

import base64
import http.client
import json
from pathlib import Path
import sys
import threading
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ai"))

from openai_client import VOICES, pcm_to_wav
from server import LessonServer

try:
    from websockets.exceptions import WebSocketException
    from websockets.sync.client import connect
except ImportError:
    WebSocketException = None
    connect = None


TOKEN = "local-test-session-token"
TRANSCRIPT = "Take the blue box."
PROPOSAL = {
    "actor": "leo",
    "speech": "Sure.",
    "actions": [{"verb": "take", "object": "blue_box", "target": ""}],
}
SPEECH_PCM = b"\x11\x22" * 4800


def sample_context():
    return {
        "active_student": "leo",
        "students": [{"id": "leo", "holding": "", "position": "desk_1",
                      "visible_items": ["blue_box", "red_box"]}],
        "items": [{"id": "blue_box", "name": "blue box", "holder": "", "position": "shelf"},
                  {"id": "red_box", "name": "red box", "holder": "", "position": "shelf"}],
        "targets": [{"id": "teacher_desk", "name": "teacher desk", "placeable": True}],
    }


def http_json(port, path, body=None, token=TOKEN):
    headers = {}
    if token is not None:
        headers["X-Leo-Token"] = token
    payload = None
    if body is not None:
        payload = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        connection.request("GET" if body is None else "POST", path, payload, headers)
        response = connection.getresponse()
        return response.status, json.loads(response.read())
    finally:
        connection.close()


class LiveRecording:
    def __init__(self, api):
        self.api = api
        self.pcm = bytearray()
        self.appended = threading.Event()
        self.closed = threading.Event()
        self.finish_count = 0

    def append(self, pcm):
        self.pcm.extend(pcm)
        self.appended.set()

    def finish(self, context):
        self.finish_count += 1
        self.api.finish_contexts.append(context)
        self.api.finish_entered.set()
        if not self.api.finish_gate.wait(3):
            raise RuntimeError("The test did not release its blocked finish call.")
        self.api.successes += 1
        return dict(self.api.proposal), self.api.transcript, self.api.uncertain

    def close(self):
        self.closed.set()


class PreparedSpeechFixture:
    def __init__(self, api):
        self.api = api
        self.calls = []
        self.closed = threading.Event()

    def speak(self, text, actor, speed, on_audio):
        self.calls.append((text, actor, speed))
        on_audio(SPEECH_PCM)
        self.api.successes += 1

    def close(self):
        self.closed.set()


class LiveAPI:
    has_key = True

    def __init__(self):
        self.successes = 0
        self.proposal = dict(PROPOSAL)
        self.transcript = TRANSCRIPT
        self.uncertain = False
        self.finish_gate = threading.Event()
        self.finish_gate.set()
        self.finish_entered = threading.Event()
        self.finish_contexts = []
        self.live_recordings = []
        self.recording_condition = threading.Condition()
        self.prepared_speech = []
        self.prepare_thread_ids = []
        self.legacy_voice_calls = []
        self.legacy_turn_calls = []
        self.legacy_speak_calls = []

    def begin_live_voice(self):
        recording = LiveRecording(self)
        with self.recording_condition:
            self.live_recordings.append(recording)
            self.recording_condition.notify_all()
        return recording

    def prepare_live_speech(self):
        self.prepare_thread_ids.append(threading.get_ident())
        speech = PreparedSpeechFixture(self)
        self.prepared_speech.append(speech)
        return speech

    def structured_response(self, name, instructions, schema, user_text, image=None, detail="low"):
        self.legacy_turn_calls.append((name, user_text, image))
        self.successes += 1
        return dict(self.proposal)

    def voice_turn(self, wav_bytes, context, image=None):
        self.legacy_voice_calls.append((wav_bytes, context, image))
        self.successes += 1
        return dict(self.proposal), self.transcript, False

    def speak(self, text, actor, speed, on_audio=None):
        self.legacy_speak_calls.append((text, actor, speed))
        if on_audio is None:
            return pcm_to_wav(SPEECH_PCM)
        on_audio(SPEECH_PCM)
        self.successes += 1


@unittest.skipIf(connect is None, "websockets is not installed")
class TestLiveChannel(unittest.TestCase):
    def setUp(self):
        self.api = LiveAPI()
        self.server = LessonServer(0, TOKEN, self.api)
        self.server_thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.server_thread.start()
        self.port = self.server.server_port

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.server_thread.join(3)

    def live_url(self):
        return f"ws://127.0.0.1:{self.port}/live"

    def open_live(self, token=TOKEN, origin=None):
        headers = {} if token is None else {"X-Leo-Token": token}
        options = {"additional_headers": headers, "proxy": None, "open_timeout": 2}
        if origin is not None:
            options["origin"] = origin
        return connect(self.live_url(), **options)

    @staticmethod
    def receive(ws, timeout=2):
        return json.loads(ws.recv(timeout=timeout))

    @staticmethod
    def start_turn(ws):
        ws.send(json.dumps({"type": "begin"}))
        ws.send(b"\x01\x02" * 4800)
        ws.send(json.dumps({"type": "commit", "context": sample_context()}))

    def wait_recording(self, index=0, appended=True):
        with self.api.recording_condition:
            self.assertTrue(self.api.recording_condition.wait_for(
                lambda: len(self.api.live_recordings) > index, timeout=2))
            recording = self.api.live_recordings[index]
        if appended:
            self.assertTrue(recording.appended.wait(2))
        return recording

    def expect_protocol_error(self, ws):
        event = self.receive(ws)
        self.assertEqual(event.get("type"), "error")
        with self.assertRaises(WebSocketException):
            ws.recv(timeout=2)

    def test_auth_health_and_origin_guard(self):
        status, health = http_json(self.port, "/health")
        self.assertEqual(status, 200)
        self.assertTrue(health["live_voice"])
        self.assertEqual(http_json(self.port, "/health", token=None)[0], 401)

        for token, origin in ((None, None), ("wrong-token", None), (TOKEN, "https://bad.invalid")):
            with self.subTest(token=token, origin=origin):
                with self.assertRaises(WebSocketException):
                    self.open_live(token=token, origin=origin)

        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})

    def test_health_hides_live_voice_when_api_methods_are_missing(self):
        class LegacyAPI:
            has_key = True

        server = LessonServer(0, TOKEN, LegacyAPI())
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            status, health = http_json(server.server_port, "/health")
            self.assertEqual(status, 200)
            self.assertFalse(health["live_voice"])
            with self.assertRaises(WebSocketException):
                connect(f"ws://127.0.0.1:{server.server_port}/live",
                        additional_headers={"X-Leo-Token": TOKEN}, proxy=None, open_timeout=2)
        finally:
            server.shutdown()
            server.server_close()
            worker.join(3)

    def test_streams_pcm_until_commit_then_returns_turn_and_speech(self):
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            first = b"\x10\x20" * 8192
            second = b"\x30\x40" * 4800
            self.assertLessEqual(len(first), 16384)
            ws.send(first)
            recording = self.wait_recording()
            self.assertFalse(self.api.finish_entered.is_set())
            ws.send(second)

            ws.send(json.dumps({"type": "ping"}))
            self.assertEqual(self.receive(ws), {"type": "pong"})
            self.assertFalse(self.api.finish_entered.is_set())

            ws.send(json.dumps({"type": "commit", "context": sample_context()}))
            turn = self.receive(ws)
            self.assertEqual(turn["type"], "turn")
            self.assertEqual(turn["data"], {
                "ok": True,
                "actor": "leo",
                "speech": "Okay.",
                "actions": [{"verb": "take", "object": "blue_box", "target": ""}],
                "transcript": TRANSCRIPT,
                "uncertain": False,
                "source": "cloud",
            })
            self.assertEqual(bytes(recording.pcm), first + second)
            self.assertEqual(self.api.finish_contexts, [sample_context()])
            self.assertTrue(recording.closed.wait(2))
            self.assertEqual(self.api.prepared_speech[0].calls, [])
            self.assertNotEqual(self.api.prepare_thread_ids[0], threading.get_ident())

            ws.send(json.dumps({"type": "speak", "actor": "leo", "speed": 0.95,
                                "text": "Okay."}))
            events = [self.receive(ws), self.receive(ws), self.receive(ws)]
            self.assertEqual(events[0], {"type": "start", "source": "cloud", "rate": 24000})
            self.assertEqual(base64.b64decode(events[1]["delta"]), SPEECH_PCM)
            self.assertEqual(events[2], {"type": "done"})
            self.assertEqual(self.api.prepared_speech[0].calls, [("Okay.", "leo", 0.95)])
            self.assertTrue(self.api.prepared_speech[0].closed.wait(2))

    def test_cancel_closes_upstream_and_allows_ping_and_restart(self):
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            ws.send(b"\x01\x02" * 4800)
            recording = self.wait_recording()
            ws.send(json.dumps({"type": "cancel"}))
            self.assertTrue(recording.closed.wait(2))
            self.assertEqual(recording.finish_count, 0)

            ws.send(json.dumps({"type": "ping"}))
            self.assertEqual(self.receive(ws), {"type": "pong"})
            self.start_turn(ws)
            turn = self.receive(ws)
            self.assertEqual(turn["type"], "turn")
            self.assertFalse(turn["data"]["uncertain"])
            self.assertEqual(len(self.api.live_recordings), 2)
            self.assertEqual(self.api.live_recordings[1].finish_count, 1)

    def test_uncertain_commit_does_not_forward_proposed_actions(self):
        self.api.uncertain = True
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            self.start_turn(ws)
            turn = self.receive(ws)
            self.assertEqual(turn["type"], "turn")
            self.assertTrue(turn["data"]["uncertain"])
            self.assertEqual(turn["data"]["actions"], [])
            self.assertEqual(turn["data"]["speech"], "Could you say that again?")
            self.assertTrue(self.api.prepared_speech[0].closed.wait(2))
            self.assertEqual(self.api.prepared_speech[0].calls, [])

    def test_rejects_empty_odd_oversized_chunks_and_too_short_recordings(self):
        invalid_chunks = (b"", b"\x01", b"\x01\x02" * 8193)
        for index, chunk in enumerate(invalid_chunks):
            with self.subTest(chunk_length=len(chunk)), self.open_live() as ws:
                self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
                ws.send(json.dumps({"type": "begin"}))
                ws.send(chunk)
                self.expect_protocol_error(ws)
                recording = self.wait_recording(index=index, appended=False)
                self.assertTrue(recording.closed.wait(2))
                self.assertEqual(recording.finish_count, 0)

        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            ws.send(b"\x01\x02" * 4799)
            recording = self.wait_recording(index=len(invalid_chunks))
            ws.send(json.dumps({"type": "commit", "context": sample_context()}))
            self.expect_protocol_error(ws)
            self.assertTrue(recording.closed.wait(2))
            self.assertEqual(recording.finish_count, 0)

    def test_second_begin_is_rejected_until_turn_is_cancelled_or_committed(self):
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            ws.send(b"\x01\x02" * 4800)
            recording = self.wait_recording()
            ws.send(json.dumps({"type": "begin"}))
            self.expect_protocol_error(ws)
            self.assertTrue(recording.closed.wait(2))
            self.assertEqual(recording.finish_count, 0)

    def test_finish_releases_cloud_slot_for_legacy_turns(self):
        self.api.finish_entered.clear()
        self.api.finish_gate.clear()
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            ws.send(b"\x01\x02" * 4800)
            self.wait_recording()
            ws.send(json.dumps({"type": "commit", "context": sample_context()}))
            self.assertTrue(self.api.finish_entered.wait(2))
            status, busy = http_json(self.port, "/turn", {
                "text": TRANSCRIPT, "context": sample_context(),
            })
            self.assertEqual(status, 409)
            self.assertFalse(busy["ok"])

            self.api.finish_gate.set()
            self.assertEqual(self.receive(ws)["type"], "turn")
            status, turn = http_json(self.port, "/turn", {
                "text": TRANSCRIPT, "context": sample_context(),
            })
            self.assertEqual(status, 200)
            self.assertEqual(turn["source"], "cloud")

    def test_disconnect_closes_upstream_and_releases_cloud_slot(self):
        ws = self.open_live()
        try:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "begin"}))
            ws.send(b"\x01\x02" * 4800)
            recording = self.wait_recording()
        finally:
            ws.close()

        self.assertTrue(recording.closed.wait(2))
        self.assertEqual(recording.finish_count, 0)
        status, turn = http_json(self.port, "/turn", {
            "text": TRANSCRIPT, "context": sample_context(),
        })
        self.assertEqual(status, 200)
        self.assertEqual(turn["source"], "cloud")

    def test_only_allowed_pupils_can_request_live_speech(self):
        with self.open_live() as ws:
            self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
            ws.send(json.dumps({"type": "speak", "actor": "teacher", "speed": 0.95,
                                "text": "Okay."}))
            self.expect_protocol_error(ws)

        expected_voices = {"leo": "echo", "max": "ballad"}
        for actor in ("leo", "max"):
            with self.subTest(actor=actor), self.open_live() as ws:
                self.assertEqual(self.receive(ws), {"type": "ready", "rate": 24000})
                self.start_turn(ws)
                self.assertEqual(self.receive(ws)["type"], "turn")
                ws.send(json.dumps({"type": "speak", "actor": actor, "speed": 0.95,
                                    "text": "Okay."}))
                self.assertEqual(self.receive(ws)["type"], "start")
                self.assertEqual(self.receive(ws)["type"], "audio")
                self.assertEqual(self.receive(ws), {"type": "done"})
                self.assertEqual(self.api.prepared_speech[-1].calls, [("Okay.", actor, 0.95)])
                self.assertEqual(VOICES[actor], expected_voices[actor])

    def test_legacy_http_audio_turn_and_streaming_speech_still_work(self):
        wav = pcm_to_wav(b"\x21\x22" * 4800)
        status, turn = http_json(self.port, "/turn", {
            "audio": base64.b64encode(wav).decode("ascii"), "context": sample_context(),
        })
        self.assertEqual(status, 200)
        self.assertEqual(turn["source"], "cloud")
        self.assertEqual(turn["actions"], PROPOSAL["actions"])
        self.assertEqual(len(self.api.legacy_voice_calls), 1)

        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=3)
        try:
            payload = json.dumps({"text": "Okay.", "actor": "max", "speed": 0.95,
                                 "stream": True}).encode("utf-8")
            connection.request("POST", "/speak", payload, {
                "Content-Type": "application/json", "X-Leo-Token": TOKEN,
            })
            response = connection.getresponse()
            self.assertEqual(response.status, 200)
            self.assertTrue(response.chunked)
            events = [json.loads(response.readline()), json.loads(response.readline())]
            events.extend(json.loads(row) for row in response.read().splitlines())
            self.assertEqual(events[0], {"type": "start", "source": "cloud", "rate": 24000})
            self.assertEqual(base64.b64decode(events[1]["delta"]), SPEECH_PCM)
            self.assertEqual(events[2], {"type": "done"})
        finally:
            connection.close()


if __name__ == "__main__":
    unittest.main()
