"""Loopback WSS protocol and simulated upstream. No provider traffic."""
import base64
import json
import threading
import unittest
from unittest.mock import patch

from test_live_channel import TOKEN, LiveAPI, connect, sample_context
from test_live_upstream import LiveSocket, PCM, sent_types
from test_realtime_voice import committed, response, transcript, updated, voice
from test_service import shape_image

from openai_client import OpenAIClient
from server import LessonServer


def context():
    return {**sample_context(), "slide": {"active": True, "index": 1}}


def successful_socket():
    return LiveSocket([updated(), committed(), transcript(), response()])


def images(stream):
    return [entry["image_url"] for event in stream.sent if event["type"] == "conversation.item.create"
            for entry in event["item"]["content"] if entry["type"] == "input_image"]


@unittest.skipIf(connect is None, "websockets is not installed")
class TestLiveSlide(unittest.TestCase):
    def setUp(self):
        self.png = shape_image()
        self.encoded = base64.b64encode(self.png).decode("ascii")
        self.socket = successful_socket()
        self.upstream = self.enterContext(patch.object(voice, "RealtimeSocket", return_value=self.socket))
        api = OpenAIClient()
        api._key = "fixture-only"
        backend = LiveAPI()
        backend.begin_live_voice = api.begin_live_voice
        server = LessonServer(0, TOKEN, backend)
        self.url = f"ws://127.0.0.1:{server.server_port}/live"
        worker = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
        worker.start()
        self.addCleanup(worker.join, 2)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

    def open(self, opt_in=True):
        headers = {"X-Leo-Token": TOKEN}
        expected = {"type": "ready", "rate": 24000}
        if opt_in:
            headers["X-Teach-Aloud-Slide"] = "1"
            expected["slide_image"] = True
            expected["max_slide_commit_bytes"] = 1024 * 1024
        ws = self.enterContext(connect(self.url, additional_headers=headers, proxy=None, open_timeout=2))
        self.assertEqual(json.loads(ws.recv(timeout=2)), expected)
        return ws

    def commit(self, ws, **fields):
        ws.send(json.dumps({"type": "begin"}))
        ws.send(PCM)
        ws.send(json.dumps({"type": "commit", "context": context(), **fields}))
        return json.loads(ws.recv(timeout=2))["type"]

    def test_slide_shares_the_single_voice_decision_and_ordinary_turn_has_none(self):
        second = successful_socket()
        self.upstream.side_effect = [self.socket, second]
        ws = self.open()
        with self.assertLogs("teach_aloud", level="INFO") as logs:
            self.assertEqual(self.commit(ws, slide_image=self.encoded), "turn")
            self.assertEqual(self.commit(ws), "turn")
        self.assertNotIn(self.encoded, "\n".join(logs.output))
        self.assertEqual(images(self.socket), ["data:image/png;base64," + self.encoded])
        self.assertEqual(images(second), [])
        self.assertEqual(self.upstream.call_count, 2)
        for stream in (self.socket, second):
            self.assertEqual(sent_types(stream).count("response.create"), 1)

    def test_existing_retry_keeps_the_same_slide(self):
        first = LiveSocket([updated(), TimeoutError()])
        self.upstream.side_effect = [first, self.socket]
        self.assertEqual(self.commit(self.open(), slide_image=self.encoded), "turn")
        self.assertEqual(images(first), ["data:image/png;base64," + self.encoded])
        self.assertEqual(images(self.socket), images(first))

    def test_large_imported_slide_arrives_in_one_commit(self):
        # The simulated provider checks transport and header validation only.
        encoded = base64.b64encode(self.png + bytes(450000)).decode("ascii")
        self.assertEqual(self.commit(self.open(), slide_image=encoded), "turn")
        self.assertEqual(images(self.socket), ["data:image/png;base64," + encoded])
        self.assertEqual(sent_types(self.socket).count("input_audio_buffer.commit"), 1)

    def test_large_frame_allowance_is_only_for_an_image(self):
        self.assertEqual(self.commit(self.open(), slide_image=self.encoded, extra="a" * 140000), "error")
        self.assertNotIn("input_audio_buffer.commit", sent_types(self.socket))

    def test_unnegotiated_image_cannot_enter_the_session(self):
        self.assertEqual(self.commit(self.open(False), slide_image=self.encoded), "error")
        self.assertNotIn("input_audio_buffer.commit", sent_types(self.socket))
        self.assertEqual(images(self.socket), [])

    def test_bad_image_or_inactive_slide_rejected_before_upstream_commit(self):
        oversized = self.png[:16] + (8193).to_bytes(4, "big") + self.png[20:]
        for options in ({"slide_image": "$"}, {"slide_image": None}, {"slide_image": "YWJj"},
                        {"slide_image": base64.b64encode(oversized).decode()},
                        {"slide_image": self.encoded, "context": {"slide": {"active": False}}}):
            with self.subTest(case=list(options)):
                self.socket = successful_socket()
                self.upstream.return_value = self.socket
                with self.open() as ws:
                    self.assertEqual(self.commit(ws, **options), "error")
                self.assertNotIn("input_audio_buffer.commit", sent_types(self.socket))
                self.assertNotIn("response.create", sent_types(self.socket))
                self.assertEqual(images(self.socket), [])
