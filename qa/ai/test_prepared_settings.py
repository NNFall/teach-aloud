"""Synthetic, offline checks for the optional voice hint on a live recording."""
from threading import Event, Lock
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from test_live_channel import LiveAPI, sample_context
from test_live_upstream import LiveSocket, PCM, sent_types, speech_events

import openai_client
from live_channel import LiveLesson, PreparedSpeech
from openai_client import APIError, OpenAIClient
from server import Lesson


def confirmed(voice, speed):
    return {"type": "session.updated", "session": {"audio": {"output": {
        "voice": voice, "speed": speed,
    }}}}


class PreparedSettingsTests(unittest.TestCase):
    def setUp(self):
        self.api = OpenAIClient()
        self.api._key = "fixture-only"
        self.connect = self.enterContext(patch.object(openai_client, "RealtimeSocket"))

    def prepare(self, stream, **settings):
        self.connect.return_value = stream
        prepared = PreparedSpeech(self.api, **settings)
        self.addCleanup(prepared.close)
        self.assertTrue(prepared._done.wait(1))
        return prepared

    def test_begin_configures_only_then_commit_waits_for_game_speak(self):
        socket = LiveSocket([confirmed("ballad", 0.8), *speech_events()[1:]])
        self.connect.return_value = socket
        backend = LiveAPI()
        backend.prepare_live_speech = self.api.prepare_live_speech
        server = SimpleNamespace(api=backend, lesson=Lesson(backend), blocked=False,
                                 cloud_slot=Lock(), invoke=lambda operation, body: operation(body))
        events = []
        lesson = LiveLesson(server, events.append)
        self.addCleanup(lesson.close)
        lesson.handle({"type": "begin", "actor": "max", "speed": 0.8})
        self.assertTrue(lesson.speech._done.wait(1))
        self.assertEqual(socket.timeline, [("send", "session.update"), ("receive", "session.updated")])
        self.assertEqual(self.api.successes, 0)
        lesson.handle(PCM)
        lesson.handle({"type": "commit", "context": sample_context()})
        self.assertEqual([event["type"] for event in events], ["turn"])
        self.assertEqual(sent_types(socket), ["session.update"])
        lesson.handle({"type": "speak", "actor": "max", "speed": 0.8, "text": "Which one?"})
        self.assertEqual(sent_types(socket), ["session.update", "conversation.item.create", "response.create"])
        self.assertEqual([event["type"] for event in events], ["turn", "start", "audio", "done"])
        self.assertEqual(self.api.successes, 1)
        self.assertEqual(socket.closes, 1)
        self.connect.assert_called_once()

    def test_old_client_and_malformed_hints_configure_only_on_speak(self):
        for settings in ({}, {"actor": "max"}, {"speed": 1.0}, {"actor": [], "speed": 1},
                         {"actor": "other", "speed": 1}, {"actor": "leo", "speed": True},
                         {"actor": "max", "speed": 0.24}, {"actor": "leo", "speed": 1.51},
                         {"actor": "max", "speed": float("nan")}, {"actor": "max", "speed": "1"}):
            with self.subTest(settings=settings):
                socket = LiveSocket(speech_events())
                prepared = self.prepare(socket, **settings)
                self.assertEqual(socket.sent, [])
                heard = []
                prepared.speak("Which one?", "leo", 0.95, heard.append)
                self.assertEqual(heard, [PCM])
                self.assertEqual(sent_types(socket), ["session.update", "conversation.item.create", "response.create"])

    def test_final_pupil_or_speed_overrides_the_hint_before_any_text(self):
        for actor, speed, voice in [("max", 0.8, "ballad"), ("leo", 1.1, "echo"), ("max", 0.65, "ballad")]:
            with self.subTest(actor=actor, speed=speed):
                socket = LiveSocket([confirmed("echo", 0.8), confirmed(voice, speed), *speech_events()[1:]])
                prepared = self.prepare(socket, actor="leo", speed=0.8)
                heard = []
                prepared.speak("Which one?", actor, speed, heard.append)
                self.assertEqual(heard, [PCM])
                self.assertEqual(socket.timeline[:6], [
                    ("send", "session.update"), ("receive", "session.updated"),
                    ("send", "session.update"), ("receive", "session.updated"),
                    ("send", "conversation.item.create"), ("send", "response.create"),
                ])
                output = socket.sent[1]["session"]["audio"]["output"]
                self.assertEqual((output["voice"], output["speed"]), (voice, speed))

    def test_unconfirmed_hint_uses_a_fresh_socket_for_actual_settings(self):
        first = LiveSocket([TimeoutError(), confirmed("echo", 1.0)])
        prepared = self.prepare(first, actor="leo", speed=1.0)
        self.assertTrue(first.closed)
        second = LiveSocket(speech_events())
        self.connect.return_value = second
        heard = []
        prepared.speak("Which one?", "max", 0.8, heard.append)
        self.assertEqual(heard, [PCM])
        self.assertEqual(sent_types(first), ["session.update"])
        self.assertEqual(sent_types(second), ["session.update", "conversation.item.create", "response.create"])
        self.assertEqual(second.sent[0]["session"]["audio"]["output"]["voice"], "ballad")

    def test_wrong_acknowledgement_never_generates_the_wrong_voice(self):
        socket = LiveSocket([confirmed("echo", 0.8), confirmed("echo", 0.8)])
        prepared = self.prepare(socket, actor="leo", speed=0.8)
        with self.assertRaises(APIError):
            prepared.speak("Which one?", "max", 0.9, self.fail)
        self.assertEqual(sent_types(socket), ["session.update", "session.update"])

    def test_denial_never_reconnects_or_sends_text(self):
        socket = LiveSocket([{"type": "error", "error": {"code": "invalid_api_key"}}])
        prepared = self.prepare(socket, actor="leo", speed=1.0)
        with self.assertRaises(APIError) as raised:
            prepared.speak("Which one?", "max", 0.8, self.fail)
        self.assertTrue(raised.exception.blocked)
        self.connect.assert_called_once()
        self.assertEqual(sent_types(socket), ["session.update"])

    def test_cancel_interrupts_the_acknowledgement_in_flight(self):
        waiting, closed = Event(), Event()

        class WaitingSocket(LiveSocket):
            def receive(self):
                waiting.set()
                closed.wait(2)
                raise EOFError

            def close(self):
                super().close()
                closed.set()

        socket = WaitingSocket([])
        self.connect.return_value = socket
        prepared = PreparedSpeech(self.api, "leo", 1.0)
        self.addCleanup(prepared.close)
        self.assertTrue(waiting.wait(1))
        prepared.close()
        self.assertTrue(closed.wait(0.5))
        self.assertTrue(prepared._done.wait(1))
        with self.assertRaises(APIError):
            prepared.speak("Which one?", "leo", 1.0, self.fail)
        self.assertEqual(socket.closes, 1)
        self.assertEqual(sent_types(socket), ["session.update"])
        self.connect.assert_called_once()
