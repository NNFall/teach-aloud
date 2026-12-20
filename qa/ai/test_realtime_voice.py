from __future__ import annotations

from array import array
import base64
import io
import json
from pathlib import Path
import struct
import sys
import unittest
from unittest import mock
import wave

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ai"))

import realtime_voice as voice
from openai_client import APIError
from realtime import RealtimeError


def recording(rate=24000, channels=1, frames=None, left=1000, right=3000):
    frames = frames if frames is not None else rate // 2
    samples = array("h")
    for _ in range(frames):
        samples.append(left)
        if channels == 2:
            samples.append(right)
    if sys.byteorder != "little":
        samples.byteswap()
    result = io.BytesIO()
    with wave.open(result, "wb") as stream:
        stream.setnchannels(channels)
        stream.setsampwidth(2)
        stream.setframerate(rate)
        stream.writeframes(samples.tobytes())
    return result.getvalue()


def updated(turn_detection=None):
    return {"type": "session.updated",
            "session": {"audio": {"input": {"turn_detection": turn_detection}}}}


def committed(item_id="audio-1"):
    return {"type": "input_audio_buffer.committed", "item_id": item_id}


def transcript(text="Take the blue box.", item_id="audio-1", scores=None):
    return {"type": "conversation.item.input_audio_transcription.completed",
            "item_id": item_id, "transcript": text,
            "logprobs": scores if scores is not None else [{"token": "Take", "logprob": -0.1}]}


def response(data=None, status="completed", name="pupil_turn"):
    if data is None:
        data = {"actor": "leo", "speech": "Done!", "actions": [
            {"verb": "take", "object": "blue_box", "target": ""},
        ]}
    return {"type": "response.done", "response": {
        "status": status, "output": [
            {"type": "function_call", "name": name, "status": "completed",
             "arguments": json.dumps(data)},
        ],
    }}


class FakeSocket:
    def __init__(self, events):
        self.events = list(events)
        self.sent = []
        self.timeline = []
        self.closed = False

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.closed = True

    def send(self, value):
        self.timeline.append(("send", value["type"]))
        self.sent.append(value)

    def receive(self):
        if not self.events:
            raise TimeoutError
        event = self.events.pop(0)
        if isinstance(event, Exception):
            raise event
        self.timeline.append(("receive", event.get("type")))
        return event


class TestRealtimeVoice(unittest.TestCase):
    def call(self, events, wav=None, image=None, context=None):
        stream = FakeSocket(events)
        with mock.patch.object(voice, "RealtimeSocket", return_value=stream):
            result = voice.coordinate_voice("safe-test-key", wav or recording(),
                                            context or {"active_student": "leo"}, image=image)
        return result, stream

    def test_manual_commit_chunks_and_result_after_transcript(self):
        result, stream = self.call([updated(), committed(), transcript(), response()],
                                   wav=recording(rate=48000, channels=2))
        data, words, uncertain = result
        self.assertEqual(words, "Take the blue box.")
        self.assertFalse(uncertain)
        self.assertEqual(data["actions"][0]["object"], "blue_box")
        self.assertEqual(data["speech"], "Okay.")
        self.assertTrue(stream.closed)
        config = stream.sent[0]["session"]
        self.assertIsNone(config["audio"]["input"]["turn_detection"])
        self.assertEqual(config["audio"]["input"]["format"], {"type": "audio/pcm", "rate": 24000})
        self.assertEqual(config["audio"]["input"]["transcription"]["languages"], ["en"])
        self.assertEqual(config["tools"][0]["parameters"], voice.TURN_SCHEMA)
        chunks = [base64.b64decode(e["audio"]) for e in stream.sent
                  if e["type"] == "input_audio_buffer.append"]
        self.assertTrue(chunks)
        self.assertTrue(all(0 < len(chunk) <= 16000 and len(chunk) % 2 == 0 for chunk in chunks))
        pcm = b"".join(chunks)
        self.assertEqual(len(pcm), 24000)  # 0.5 seconds of mono PCM16 at 24 kHz
        self.assertEqual(struct.unpack_from("<h", pcm, 0)[0], 2000)
        self.assertLess(stream.timeline.index(("send", "input_audio_buffer.commit")),
                        stream.timeline.index(("receive", "input_audio_buffer.committed")))
        self.assertLess(stream.timeline.index(("receive", "input_audio_buffer.committed")),
                        stream.timeline.index(("send", "response.create")))

    def test_transcript_can_arrive_after_response_done(self):
        result, stream = self.call([updated(), committed(), response(), transcript()])
        self.assertEqual(result[1], "Take the blue box.")
        self.assertFalse(result[2])
        self.assertTrue(stream.closed)

    def test_transcript_can_arrive_before_commit_acknowledgement(self):
        result, _ = self.call([updated(), transcript(), committed(), response()])
        self.assertFalse(result[2])
        self.assertEqual(result[1], "Take the blue box.")

    def test_low_confidence_before_ack_never_requests_model_actions(self):
        scores = [{"token": "blue", "logprob": -2.4}]
        result, stream = self.call([updated(), transcript(scores=scores), committed()])
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])
        self.assertNotIn("response.create", [e["type"] for e in stream.sent])

    def test_low_confidence_after_model_completion_discards_actions(self):
        scores = [{"token": "blue", "logprob": -3.0}]
        result, _ = self.call([updated(), committed(), response(), transcript(scores=scores)])
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])

    def test_failed_or_missing_transcript_discards_actions(self):
        failed = {"type": "conversation.item.input_audio_transcription.failed", "item_id": "audio-1"}
        result, _ = self.call([updated(), committed(), response(), failed])
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])
        result, stream = self.call([updated(), committed(), response()])
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])
        self.assertTrue(stream.closed)

    def test_unrelated_transcription_is_not_used(self):
        result, _ = self.call([updated(), committed(), response(), transcript(item_id="other")])
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])

    def test_slide_png_is_sent_as_image_data(self):
        image = b"\x89PNG\r\n\x1a\n" + b"x" * 100000
        _, stream = self.call([updated(), committed(), transcript(), response()], image=image)
        item = next(e["item"] for e in stream.sent if e["type"] == "conversation.item.create")
        image_part = item["content"][1]
        self.assertEqual(image_part["type"], "input_image")
        self.assertEqual(base64.b64decode(image_part["image_url"].split(",", 1)[1]), image)

    def test_no_vad_confirmation_stops_turn(self):
        stream = FakeSocket([updated({"type": "server_vad"})])
        with mock.patch.object(voice, "RealtimeSocket", return_value=stream):
            with self.assertRaises(APIError):
                voice.coordinate_voice("safe-test-key", recording(), {})
        self.assertTrue(stream.closed)
        self.assertNotIn("input_audio_buffer.commit", [e["type"] for e in stream.sent])

    def test_malformed_output_never_becomes_an_action(self):
        for event in [
            response(name="wrong_tool"),
            response({"actor": "leo", "speech": "Okay.", "actions": [{"verb": "delete_all"}]}),
            response(status="incomplete"),
            response({"actor": "leo", "speech": "Okay.", "actions": [], "extra": 1}),
        ]:
            with self.subTest(event=event):
                stream = FakeSocket([updated(), committed(), transcript(), event])
                with mock.patch.object(voice, "RealtimeSocket", return_value=stream):
                    with self.assertRaises(APIError):
                        voice.coordinate_voice("safe-test-key", recording(), {})
                self.assertTrue(stream.closed)

    def test_region_failure_is_blocked_and_does_not_expose_key(self):
        with mock.patch.object(voice, "RealtimeSocket", side_effect=RealtimeError(403)):
            with self.assertRaises(APIError) as error:
                voice.coordinate_voice("sensitive-test-key", recording(), {})
        self.assertTrue(error.exception.blocked)
        self.assertNotIn("sensitive-test-key", str(error.exception))
        region = {"type": "error", "error": {"code": "unsupported_country_region_territory"}}
        stream = FakeSocket([region])
        with mock.patch.object(voice, "RealtimeSocket", return_value=stream):
            with self.assertRaises(APIError) as error:
                voice.coordinate_voice("sensitive-test-key", recording(), {})
        self.assertTrue(error.exception.blocked)
        self.assertTrue(stream.closed)

    def test_timeout_and_bad_audio_are_safe(self):
        stream = FakeSocket([updated(), committed(), TimeoutError()])
        with mock.patch.object(voice, "RealtimeSocket", return_value=stream):
            with self.assertRaises(APIError):
                voice.coordinate_voice("safe-test-key", recording(), {})
        self.assertTrue(stream.closed)
        with mock.patch.object(voice, "RealtimeSocket") as connect:
            with self.assertRaises(APIError):
                voice.coordinate_voice("safe-test-key", b"bad-audio", {})
            connect.assert_not_called()

    def test_upsampling_preserves_constant_level(self):
        pcm = voice._pcm_24k(recording(rate=8000, frames=4000, left=1500))
        self.assertEqual(len(pcm), 24000)
        self.assertEqual(struct.unpack_from("<h", pcm, 0)[0], 1500)
        self.assertEqual(struct.unpack_from("<h", pcm, len(pcm)-2)[0], 1500)


if __name__ == "__main__":
    unittest.main(verbosity=2)
