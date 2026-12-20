from __future__ import annotations

from array import array
import base64
import io
import json
from pathlib import Path
import struct
import sys
from threading import Event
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
        result, streams, _ = self.call_attempts(events, [], wav=wav, image=image, context=context)
        return result, streams[0]

    def call_attempts(self, *attempts, wav=None, image=None, context=None):
        streams = [FakeSocket(events) for events in attempts]
        with mock.patch.object(voice, "RealtimeSocket", side_effect=streams) as connect:
            result = voice.coordinate_voice("safe-test-key", wav or recording(),
                                            context or {"active_student": "leo"}, image=image)
        self.assertTrue(all(stream.closed for stream in streams[:connect.call_count]))
        return result, streams, connect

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

    def test_low_confidence_retries_once_with_same_audio_and_scene(self):
        weak = transcript(scores=[{"token": "blue", "logprob": -2.7}])
        with self.assertLogs("teach_aloud", level="INFO") as logs:
            result, streams, connect = self.call_attempts(
                [updated(), weak, committed()],
                [updated(), committed(), response(), transcript()],
                context={"active_student": "leo", "diagnostic_fixture": "private context"},
            )
        self.assertEqual(connect.call_count, 2)
        self.assertEqual(result[0]["actions"], [{"verb": "take", "object": "blue_box", "target": ""}])
        self.assertFalse(result[2])
        self.assertEqual(
            [event for event in streams[0].sent if event["type"] != "response.create"],
            [event for event in streams[1].sent if event["type"] != "response.create"],
        )
        self.assertEqual(sum(event["type"] == "response.create" for stream in streams
                             for event in stream.sent), 1)
        self.assertEqual(len(logs.output), 2)
        self.assertRegex(logs.output[0], r"attempt=1 reason=transcript_low_confidence elapsed_ms=\d+$")
        self.assertRegex(logs.output[1], r"attempt=2 reason=ok elapsed_ms=\d+$")
        for private in ("safe-test-key", "private context", "Take the blue box.", "blue"):
            self.assertNotIn(private, " ".join(logs.output))

    def test_two_uncertain_attempts_discard_all_proposed_actions(self):
        weak = transcript(scores=[{"token": "blue", "logprob": -2.7}])
        result, streams, connect = self.call_attempts(
            [updated(), committed(), response(), weak],
            [updated(), committed(), response(), weak],
        )
        self.assertEqual(connect.call_count, 2)
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])
        self.assertTrue(all(any(event["type"] == "response.create" for event in stream.sent)
                            for stream in streams))

    def test_recognition_and_temporary_failures_recover_on_second_attempt(self):
        failed = {"type": "conversation.item.input_audio_transcription.failed", "item_id": "audio-1",
                  "error": {"code": "audio_unintelligible", "type": "transcription_error"}}
        failed_transcription_service = {**failed, "error": {"type": "server_error"}}
        failed_response = {"type": "response.done", "response": {
            "status": "failed", "status_details": {"error": {"type": "server_error"}},
        }}
        cases = [
            ("transcription_failed", [updated(), failed, committed()]),
            ("transcription_failed", [updated(), committed(), response(), failed_transcription_service]),
            ("transcript_empty", [updated(), committed(), transcript("  ")]),
            ("transcript_timeout", [updated(), committed(), response(), TimeoutError()]),
            ("timeout", [updated(), committed(), TimeoutError()]),
            ("connection", [updated(), ConnectionResetError()]),
            ("connection", [RealtimeError()]),
            ("upstream_temporary", [RealtimeError(503)]),
            ("upstream_temporary", [{"type": "error", "error": {"type": "server_error"}}]),
            ("upstream_temporary", [updated(), committed(), failed_response]),
        ]
        for reason, events in cases:
            with self.subTest(reason=reason, events=events):
                with self.assertLogs("teach_aloud", level="INFO") as logs:
                    result, _, connect = self.call_attempts(
                        events, [updated(), committed(), transcript(), response()],
                    )
                self.assertEqual(connect.call_count, 2)
                self.assertIn(f"attempt=1 reason={reason} ", logs.output[0])
                self.assertFalse(result[2])
                self.assertEqual(len(result[0]["actions"]), 1)

    def test_restart_after_failed_websocket_upgrade(self):
        stream = FakeSocket([updated(), committed(), transcript(), response()])
        with mock.patch.object(voice, "RealtimeSocket", side_effect=[RealtimeError(502), stream]) as connect:
            result = voice.coordinate_voice("safe-test-key", recording(), {})
        self.assertEqual(connect.call_count, 2)
        self.assertFalse(result[2])

    def test_weak_article_by_itself_does_not_trigger_retry(self):
        scores = [{"token": "Take", "logprob": -0.1}, {"token": " the", "logprob": -3.1},
                  {"token": " blue", "logprob": -0.2}, {"token": " box", "logprob": -0.1}]
        result, _, connect = self.call_attempts([updated(), committed(), transcript(scores=scores), response()])
        self.assertFalse(result[2])
        self.assertEqual(connect.call_count, 1)
        scores[2]["logprob"] = -2.1
        self.assertTrue(voice._uncertain("Take the blue box.", scores))

    def test_different_colors_or_pupils_in_the_two_transcripts_block_actions(self):
        cases = [
            ("Take the red box.", "Take the blue box."),
            ("Max, take the blue box.", "Leo, take the blue box."),
            ("Max, give the blue box to Leo.", "Leo, give the blue box to Max."),
        ]
        for first, second in cases:
            with self.subTest(first=first, second=second):
                weak = transcript(first, scores=[{"token": "box", "logprob": -3.0}])
                result, _, connect = self.call_attempts(
                    [updated(), committed(), weak],
                    [updated(), committed(), response(), transcript(second)],
                )
                self.assertEqual(connect.call_count, 2)
                self.assertEqual(result[1], "")
                self.assertTrue(result[2])
                self.assertEqual(result[0]["actions"], [])

    def test_model_failure_after_first_transcript_keeps_reference_conflict_check(self):
        failure = {"type": "error", "error": {"type": "server_error"}}
        result, _, connect = self.call_attempts(
            [updated(), committed(), transcript("Take the red box."), failure],
            [updated(), committed(), transcript(), response()],
        )
        self.assertEqual(connect.call_count, 2)
        self.assertTrue(result[2])
        self.assertEqual(result[0]["actions"], [])

    def test_semantic_clarification_keeps_its_question_without_retry(self):
        clarification = response({"actor": "leo", "speech": "Which one?", "actions": []})
        result, _, connect = self.call_attempts(
            [updated(), committed(), transcript("Take the box."), clarification],
        )
        self.assertEqual(connect.call_count, 1)
        self.assertFalse(result[2])
        self.assertEqual(result[0]["speech"], "Which one?")
        self.assertEqual(result[0]["actions"], [])

    def test_same_commit_acknowledgement_does_not_request_a_second_plan(self):
        _, stream = self.call([updated(), committed(), committed(), transcript(), response()])
        self.assertEqual(sum(event["type"] == "response.create" for event in stream.sent), 1)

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

    def test_auth_quota_and_parameter_errors_never_retry(self):
        for status in (400, 401, 403, 404, 429):
            with self.subTest(status=status):
                with mock.patch.object(voice, "RealtimeSocket", side_effect=RealtimeError(status)) as connect:
                    with self.assertRaises(APIError) as error:
                        voice.coordinate_voice("safe-test-key", recording(), {})
                self.assertEqual(connect.call_count, 1)
                self.assertEqual(error.exception.blocked, status in (401, 403, 429))

        for info in ({"type": "invalid_request_error"}, {"param": "audio.format"},
                     {"code": "insufficient_quota"}, {"code": "invalid_value"}):
            with self.subTest(info=info):
                failed = {"type": "conversation.item.input_audio_transcription.failed",
                          "item_id": "audio-1", "error": info}
                stream = FakeSocket([updated(), failed, committed()])
                with mock.patch.object(voice, "RealtimeSocket", return_value=stream) as connect:
                    with self.assertRaises(APIError):
                        voice.coordinate_voice("safe-test-key", recording(), {})
                self.assertEqual(connect.call_count, 1)

    def test_two_timeouts_stop_and_bad_or_silent_audio_make_no_request(self):
        streams = [FakeSocket([updated(), committed(), TimeoutError()]) for _ in range(2)]
        with mock.patch.object(voice, "RealtimeSocket", side_effect=streams) as connect:
            with self.assertRaisesRegex(APIError, "timed out"):
                voice.coordinate_voice("safe-test-key", recording(), {})
        self.assertEqual(connect.call_count, 2)
        self.assertTrue(all(stream.closed for stream in streams))

        with mock.patch.object(voice, "RealtimeSocket") as connect:
            for wav in (b"bad-audio", recording(frames=0)):
                with self.assertRaises(APIError):
                    voice.coordinate_voice("safe-test-key", wav, {})
            result = voice.coordinate_voice("safe-test-key", recording(left=0), {})
            self.assertTrue(result[2])
            self.assertEqual(result[0]["actions"], [])
            connect.assert_not_called()

    def test_caller_deadline_applies_even_if_transport_has_not_returned(self):
        release = Event()
        exited = Event()

        def stalled_connection(*_):
            try:
                if not release.wait(5):
                    self.fail("The coordinator remained blocked in the transport.")
                raise TimeoutError
            finally:
                exited.set()

        with mock.patch.object(voice, "RealtimeSocket", side_effect=stalled_connection) as connect:
            try:
                with self.assertLogs("teach_aloud", level="INFO") as logs:
                    with self.assertRaisesRegex(APIError, "timed out"):
                        voice.coordinate_voice("safe-test-key", recording(), {}, timeout=0.1)
                self.assertIn("voice_deadline reason=timeout ", logs.output[0])
            finally:
                release.set()
                self.assertTrue(exited.wait(1))
            self.assertEqual(connect.call_count, 1)

    def test_upsampling_preserves_constant_level(self):
        pcm = voice._pcm_24k(recording(rate=8000, frames=4000, left=1500))
        self.assertEqual(len(pcm), 24000)
        self.assertEqual(struct.unpack_from("<h", pcm, 0)[0], 1500)
        self.assertEqual(struct.unpack_from("<h", pcm, len(pcm)-2)[0], 1500)


if __name__ == "__main__":
    unittest.main(verbosity=2)
