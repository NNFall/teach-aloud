"""Replay a pupil's words using only in-memory lesson turns."""
import sys
import time
import unittest
from pathlib import Path
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from server import Lesson


TAKE = {"verb": "take", "object": "red_box", "target": ""}
WRONG_PLAN = {"actor": "max", "speech": "Okay.", "actions": [TAKE]}


def pupil(text="The wheel is 2.5 cm wide.", actor="leo", mode="cloud"):
    return {"role": "student", "actor": actor, "mode": mode, "text": text}


def scene(*rows, selected="leo"):
    return {"active_student": selected, "items": ["red_box", "blue_box"], "history": list(rows)}


class RepeatLessonTests(unittest.TestCase):
    def setUp(self):
        self.api = Mock()
        self.api.structured_response.side_effect = AssertionError("Unexpected additional model call")
        self.lesson = Lesson(self.api)

    def voice(self, words, context, proposal=WRONG_PLAN, uncertain=False):
        return self.lesson.voice_result((proposal, words, uncertain), context, None, time.monotonic())

    def test_strict_replay_discards_voice_proposal_and_keeps_verbatim_answer(self):
        row = pupil()
        for words in ("Can you repeat that?", "One more time.", "Please repeat", "Say it again!",
                      "Leo, could you please repeat it?", "Once more, please.", "Again?",
                      "Can you say that one more time, Leo?", "What did you just say?",
                      "Could you repeat your last sentence?", "Please, Leo, say that again.",
                      "Sorry, can you repeat that, please?", "Could you say it once more?", "Pardon?"):
            with self.subTest(words=words):
                result = self.voice(words, scene(row))
                self.assertEqual((result["speech"], result["actions"], result["actor"]), (row["text"], [], "leo"))
                self.assertTrue(result["repeat_previous"])
                self.assertEqual(result["transcript"], words)
        self.api.structured_response.assert_not_called()

    def test_question_and_clarification_use_the_same_path_as_an_answer(self):
        for row in (pupil("Which way did it go?", mode="question"), pupil("Which one?"), pupil("Okay.")):
            context = scene(row)
            for proposal in ({"speech": "What did you say?"}, {"speech": ""}, WRONG_PLAN):
                result = self.voice("Repeat that, please.", context, proposal)
                self.assertEqual((result["speech"], result["actions"]), (row["text"], []))
                self.assertTrue(result["repeat_previous"])
            typed = self.lesson.turn({"text": "Please repeat.", "context": context})
            self.assertEqual((typed["speech"], typed["actions"]), (row["text"], []))
            self.assertTrue(typed["repeat_previous"])

    def test_only_the_last_explicit_speaker_is_eligible(self):
        line = pupil("It's a motor.", "max")
        for words in ("Max, please repeat.", "Can you repeat that, Max?", "One more time Max"):
            result = self.voice(words, scene(line))
            self.assertEqual((result["actor"], result["speech"], result["actions"]), ("max", line["text"], []))
            self.assertTrue(result["repeat_previous"])
        for words, context in (
            ("Please repeat.", scene(pupil(), line)),
            ("Leo, say it again.", scene(line, selected="max")),
            ("One more time.", scene(pupil(), {"role": "student", "text": "Hello."})),
            ("Again?", scene(pupil(), {"role": "teacher", "actor": "leo", "text": "Good."})),
            ("Repeat.", scene(pupil(), {})),
            ("Repeat.", scene(pupil("A sentence. Another sentence."))),
            ("Can you repeat that?", scene()),
        ):
            with self.subTest(words=words, context=context):
                result = self.voice(words, context)
                self.assertFalse(result.get("repeat_previous"))
                self.assertEqual((result["speech"], result["actions"]), ("What should I repeat?", []))

    def test_uncertain_or_incomplete_audio_never_starts_replay(self):
        context = scene(pupil("Which wheel?", mode="question"))
        for result in (self.voice("Repeat that.", context, uncertain=True),
                       self.voice("Please repeat...", context)):
            self.assertFalse(result.get("repeat_previous"))
            self.assertEqual(result["actions"], [])
            self.assertTrue(result["uncertain"] or result.get("incomplete"))

    def test_simplifying_and_repeating_an_action_are_distinct(self):
        context = scene(pupil("Which wheel should we use?", mode="question"))
        result = self.voice("Can you say that in simpler words?", context, {"speech": "Which wheel?"})
        self.assertEqual(result["speech"], "Which wheel?")
        self.assertFalse(result.get("repeat_previous"))
        for words in ("Do that again.", "Can you repeat the action?", "Take the red box again."):
            result = self.voice(words, scene(pupil("Okay.")))
            self.assertFalse(result.get("repeat_previous"))
            self.assertEqual(result["actions"], [TAKE])

    def test_request_for_a_simpler_version_can_still_repair_a_wrong_plan(self):
        context = scene(pupil("Which wheel should we use?", mode="question"))
        self.api.structured_response.side_effect = [{"speech": "Which wheel?", "actions": [TAKE]}]
        result = self.voice("Repeat that more simply.", context)
        self.assertEqual((result["speech"], result["actions"]), ("Which wheel?", []))
        self.assertFalse(result.get("repeat_previous"))
        self.assertEqual(self.api.structured_response.call_args.args[0], "pupil_reply")

    def test_replay_does_not_consume_or_execute_a_pending_request(self):
        context = scene({"role": "teacher", "actor": "leo", "text": "Take the box."}, pupil("Which one?"))
        context["pending"] = {"request": "Take the box.", "question": "Which one?"}
        result = self.voice("One more time, please.", context)
        self.assertEqual((result["speech"], result["actions"]), ("Which one?", []))
        self.assertTrue(result["repeat_previous"])
        self.assertEqual(self.voice("The red one.", context)["actions"], [TAKE])


if __name__ == "__main__":
    unittest.main()
