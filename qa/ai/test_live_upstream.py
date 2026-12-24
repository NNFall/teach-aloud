"""Tests for the upstream WebSockets using synthetic events and PCM."""

import base64
import json
from threading import Event, Thread
import time
import unittest
from unittest.mock import patch

from test_realtime_voice import FakeSocket, committed, response, transcript, updated, voice

import openai_client
from openai_client import APIError, OpenAIClient
from realtime import RealtimeError


PCM = b"\xe8\x03" * 4800


class LiveSocket(FakeSocket):
    def __init__(self, events):
        super().__init__(events)
        self.deadline = 0
        self.closes = 0

    def close(self):
        self.closed = True
        self.closes += 1


def sent_types(stream):
    return [event["type"] for event in stream.sent]


def sent_pcm(stream):
    return b"".join(base64.b64decode(event["audio"]) for event in stream.sent
                    if event["type"] == "input_audio_buffer.append")


def speech_events(final=None):
    events = [
        {"type": "session.updated"},
        {"type": "response.output_audio_transcript.delta", "delta": "Which one"},
        {"type": "response.output_audio.delta", "delta": base64.b64encode(PCM).decode()},
        {"type": "response.output_audio_transcript.done", "transcript": "Which one?"},
    ]
    events.append(final or {"type": "response.done", "response": {"status": "completed"}})
    return events


class TestLiveUpstream(unittest.TestCase):
    def setUp(self):
        self.api = OpenAIClient()
        self.api._key = "synthetic-key"

    def test_append_precedes_release_and_reply_is_requested_without_waiting_for_ack(self):
        stream = LiveSocket([updated(), transcript(), response(), committed()])
        with patch.object(voice, "RealtimeSocket", return_value=stream) as connect:
            with self.assertLogs("teach_aloud", level="INFO") as logs:
                session = self.api.begin_live_voice()
                session.append(PCM[:2000])
                self.assertEqual(sent_pcm(stream), PCM[:2000])
                session.append(PCM[2000:])
                self.assertEqual(sent_pcm(stream), PCM)
                self.assertEqual(sent_types(stream), [
                    "session.update", "input_audio_buffer.append", "input_audio_buffer.append",
                ])
                data, words, uncertain = session.finish({"pointed": "private_release_target"})
        self.assertEqual(words, "Take the blue box.")
        self.assertEqual(data["actions"][0]["object"], "blue_box")
        self.assertFalse(uncertain)
        self.assertEqual(sent_types(stream)[-3:], [
            "conversation.item.create", "input_audio_buffer.commit", "response.create",
        ])
        self.assertLess(stream.timeline.index(("send", "response.create")),
                        stream.timeline.index(("receive", "input_audio_buffer.committed")))
        context = stream.sent[-3]["item"]["content"][0]["text"].split(": ", 1)[1]
        self.assertEqual(json.loads(context)["pointed"], "private_release_target")
        config = stream.sent[0]["session"]["audio"]["input"]
        self.assertEqual(config["format"], {"type": "audio/pcm", "rate": 24000})
        self.assertIsNone(config["turn_detection"])
        self.assertEqual(connect.call_count, 1)
        self.assertTrue(stream.closed)
        self.assertEqual(self.api.successes, 1)
        safe_log = " ".join(logs.output)
        for marker in ("setup_ms=", "commit_to_decision_ms=", "commit_to_transcript_ms="):
            self.assertIn(marker, safe_log)
        for private in ("synthetic-key", "private_release_target", "Take the blue box."):
            self.assertNotIn(private, safe_log)

    def test_failure_during_append_replays_all_pcm_on_one_fresh_connection(self):
        class DroppedSocket(LiveSocket):
            def send(self, value):
                if value["type"] == "input_audio_buffer.append" and sent_pcm(self):
                    raise ConnectionResetError
                super().send(value)

        first = DroppedSocket([updated()])
        replay = LiveSocket([updated(), committed(), committed(), transcript(), response()])
        with patch.object(voice, "RealtimeSocket", side_effect=[first, replay]) as connect:
            session = self.api.begin_live_voice()
            session.append(PCM[:2000])
            session.append(PCM[2000:5000])
            session.append(PCM[5000:])
            self.assertEqual(sent_pcm(first), PCM[:2000])
            self.assertEqual(replay.sent, [])
            result = session.finish({})
        self.assertFalse(result[2])
        self.assertEqual(sent_pcm(replay), PCM)
        self.assertEqual(sent_types(replay).count("response.create"), 1)
        self.assertNotIn("input_audio_buffer.commit", sent_types(first))
        self.assertEqual(connect.call_count, 2)
        self.assertTrue(first.closed and replay.closed)

    def test_temporary_setup_failure_uses_the_single_replay_but_blocked_setup_does_not(self):
        replay = LiveSocket([updated(), committed(), transcript(), response()])
        with patch.object(voice, "RealtimeSocket", side_effect=[RealtimeError(503), replay]) as connect:
            session = self.api.begin_live_voice()
            session.append(PCM)
            self.assertEqual(replay.sent, [])
            self.assertFalse(session.finish({})[2])
        self.assertEqual(connect.call_count, 2)
        self.assertEqual(sent_pcm(replay), PCM)

        with patch.object(voice, "RealtimeSocket", side_effect=RealtimeError(403)) as connect:
            with self.assertRaises(APIError) as raised:
                self.api.begin_live_voice()
        self.assertTrue(raised.exception.blocked)
        self.assertEqual(connect.call_count, 1)

    def test_conflicting_retry_discards_both_proposals(self):
        scores = [{"token": "red", "logprob": -3.2}]
        first = LiveSocket([updated(), response(), transcript("Take the red box.", scores=scores), committed()])
        retry = LiveSocket([updated(), response(), committed(), transcript()])
        with patch.object(voice, "RealtimeSocket", side_effect=[first, retry]) as connect:
            session = self.api.begin_live_voice()
            session.append(PCM)
            data, transcript_text, uncertain = session.finish({})
        self.assertEqual(sent_pcm(first), sent_pcm(retry))
        self.assertEqual(sent_types(first).count("response.create"), 1)
        self.assertEqual(sent_types(retry).count("response.create"), 1)
        self.assertEqual(connect.call_count, 2)
        self.assertEqual((data["actions"], transcript_text, uncertain), ([], "", True))

    def test_without_a_matching_transcript_never_accepts_the_model_plan(self):
        streams = [LiveSocket([updated(), response(), transcript(item_id="other"), committed()])
                   for _ in range(2)]
        with patch.object(voice, "RealtimeSocket", side_effect=streams) as connect:
            session = self.api.begin_live_voice()
            session.append(PCM)
            data, words, uncertain = session.finish({})
        self.assertEqual((data["actions"], words, uncertain), ([], "", True))
        self.assertEqual(connect.call_count, 2)
        self.assertTrue(all(stream.closed for stream in streams))

    def test_cancel_before_commit_and_reject_invalid_pcm_without_transmitting(self):
        stream = LiveSocket([updated()])
        with patch.object(voice, "RealtimeSocket", return_value=stream) as connect:
            session = self.api.begin_live_voice()
            for bad_chunk in (b"\x00", b"\x00" * (voice.MAX_LIVE_PCM_BYTES + 2)):
                with self.assertRaises(APIError):
                    session.append(bad_chunk)
            session.append(PCM)
            session.close()
            session.close()
            with self.assertRaises(APIError):
                session.finish({})
            with self.assertRaises(APIError):
                session.append(PCM)
        self.assertEqual(stream.closes, 1)
        self.assertEqual(sent_types(stream), ["session.update", "input_audio_buffer.append"])
        self.assertEqual(connect.call_count, 1)

    def test_empty_short_and_silent_audio_are_never_committed(self):
        for pcm in (b"", PCM[:100], bytes(len(PCM))):
            with self.subTest(length=len(pcm), samples=pcm[:2]):
                stream = LiveSocket([updated()])
                with patch.object(voice, "RealtimeSocket", return_value=stream):
                    session = self.api.begin_live_voice()
                    session.append(pcm)
                    result = session.finish({})
                self.assertTrue(result[2])
                self.assertFalse(result[0]["actions"])
                self.assertNotIn("input_audio_buffer.commit", sent_types(stream))
                self.assertTrue(stream.closed)

    def test_close_cancels_decision_without_replay(self):
        reading = Event()
        disconnected = Event()
        outcomes = []

        class WaitingSocket(LiveSocket):
            def receive(self):
                if self.events:
                    return super().receive()
                reading.set()
                if not disconnected.wait(2):
                    raise AssertionError("Cancellation did not close the active voice socket.")
                raise ConnectionResetError

            def close(self):
                super().close()
                disconnected.set()

        stream = WaitingSocket([updated()])
        with patch.object(voice, "RealtimeSocket", return_value=stream) as connect:
            session = self.api.begin_live_voice()
            session.append(PCM)

            def finish():
                try:
                    outcomes.append(session.finish({}))
                except APIError as error:
                    outcomes.append(error)

            task = Thread(target=finish, daemon=True)
            task.start()
            try:
                self.assertTrue(reading.wait(1))
            finally:
                session.close()
                task.join(2)
        self.assertFalse(task.is_alive())
        self.assertEqual(len(outcomes), 1)
        self.assertIsInstance(outcomes[0], APIError)
        self.assertEqual(connect.call_count, 1)
        self.assertEqual(stream.closes, 1)

    def test_speech_connects_early_and_configures_the_selected_pupil_at_speak(self):
        stream = LiveSocket(speech_events())
        heard = []
        with patch.object(openai_client, "RealtimeSocket", return_value=stream) as connect:
            speech = self.api.prepare_live_speech()
            connect.assert_called_once()
            self.assertFalse(stream.sent)
            # A socket that warmed at key-down may be older than a request timeout.
            stream.deadline = time.monotonic() - 30
            speech.speak("Which one?", "max", 0.95,
                         lambda chunk: heard.append((chunk, len(stream.events))))
            self.assertGreater(stream.deadline, time.monotonic())
            with self.assertRaises(APIError):
                speech.speak("Hi!", "leo", 1.0, None)
            speech.close()
        self.assertEqual(connect.call_count, 1)
        self.assertEqual(heard, [(PCM, 2)])
        output = stream.sent[0]["session"]["audio"]["output"]
        self.assertEqual((output["voice"], output["speed"]), ("ballad", 0.95))
        self.assertEqual(stream.closes, 1)
        self.assertEqual(self.api.successes, 1)

    @patch.object(openai_client.time, "sleep", return_value=None)
    def test_prepared_speech_retries_setup_once_and_never_repeats_a_partial_reply(self, _sleep):
        retry = LiveSocket(speech_events())
        with patch.object(openai_client, "RealtimeSocket", side_effect=[TimeoutError(), retry]) as connect:
            speech = self.api.prepare_live_speech()
            self.assertEqual(connect.call_count, 1)
            heard = []
            speech.speak("Which one?", "leo", 1.0, heard.append)
        self.assertEqual(connect.call_count, 2)
        self.assertEqual(heard, [PCM])

        partial = LiveSocket(speech_events(final=TimeoutError()))
        with patch.object(openai_client, "RealtimeSocket", return_value=partial) as connect:
            speech = self.api.prepare_live_speech()
            heard = []
            with self.assertRaises(APIError):
                speech.speak("Which one?", "leo", 1.0, heard.append)
        self.assertEqual(connect.call_count, 1)
        self.assertEqual(heard, [PCM])
        self.assertTrue(partial.closed)


if __name__ == "__main__":
    unittest.main()
