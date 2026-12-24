"""Check audio/dialogue reconciliation with fictional lesson turns and no provider."""
import base64
import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import model_context
from openai_client import APIError, pcm_to_wav
from server import Lesson
from test_realtime_voice import FakeSocket, committed, response, transcript, updated
import realtime_voice


AUDIO = base64.b64encode(pcm_to_wav(b"\x80\x04" * 4800)).decode()
TAKE = {"verb": "take", "object": "red_box", "target": ""}
PLACE = {"verb": "place", "object": "red_box", "target": "teacher_desk"}


def voice_proposal(speech, actions=None):
    return {"actor": "leo", "speech": speech, "actions": actions or []}


def pupil_line(text, mode="cloud", actor="leo"):
    return {"role": "student", "actor": actor, "mode": mode, "text": text}


def scene(**changes):
    return {
        "active_student": "leo",
        "items": ["blue_box", "red_box", "window"],
        "targets": ["teacher_desk", "window"],
        **changes,
    }


class FixtureAPI:
    def __init__(self, words, proposal, repair=None, uncertain=False):
        self.voice_result = proposal, words, uncertain
        self.repair = repair
        self.calls = []

    def voice_turn(self, wav, context, image):
        self.calls.append(("realtime", None))
        return self.voice_result

    def structured_response(self, name, instructions, schema, text, image):
        self.calls.append((name, json.loads(text)))
        if isinstance(self.repair, APIError):
            raise self.repair
        return self.repair


class ConversationTests(unittest.TestCase):
    def check_voice(self, words, proposal, context=None, repair=None, uncertain=False):
        api = FixtureAPI(words, proposal, repair, uncertain)
        result = Lesson(api).turn({"audio": AUDIO, "context": context or scene()})
        return result, api.calls

    def test_normal_dialogue_and_authored_command_need_no_second_request(self):
        for words, reply in (
            ("Good afternoon, Max.", "Hi, teacher!"),
            ("The little motor turns slowly.", "Can we make it faster?"),
            ("What color is it?", "It looks green."),
        ):
            with self.subTest(words=words):
                result, calls = self.check_voice(words, voice_proposal(reply))
                self.assertEqual((result["speech"], result["actions"]), (reply, []))
                self.assertEqual(calls, [("realtime", None)])
        result, calls = self.check_voice("Max, bring the red box and put it on my desk.",
                                        voice_proposal("Okay.", [TAKE, PLACE]))
        self.assertEqual((result["actor"], result["actions"]), ("max", [TAKE, PLACE]))
        self.assertEqual(calls, [("realtime", None)])

    def test_own_intention_with_unrelated_clarification_is_repaired_from_transcript(self):
        words = "I'll show you my first drawing now."
        result, calls = self.check_voice(words, voice_proposal("Which bottle do you mean, teacher?"),
                                        repair={"speech": "Can I see your drawing?", "actions": [TAKE]})
        self.assertEqual((result["speech"], result["actions"]), ("Can I see your drawing?", []))
        self.assertEqual(calls[1][0], "pupil_reply")
        self.assertEqual(calls[1][1]["teacher_text"], words)
        self.assertEqual(len(calls), 2)

    def test_asks_for_simpler_pupil_line_when_teacher_did_not_understand(self):
        context = scene(history=[pupil_line("Shall we connect the two wires?")])
        words = "Sorry, I didn't catch that, Leo."
        result, calls = self.check_voice(words, voice_proposal("Okay, teacher."),
                                        context, {"speech": "Can we join the wires?"})
        self.assertEqual(result["speech"], "Can we join the wires?")
        self.assertEqual([name for name, _ in calls], ["realtime", "pupil_reply"])
        self.assertEqual(calls[1][1]["scene"]["history"][0]["text"], "Shall we connect the two wires?")
        result, _ = self.check_voice(words, voice_proposal("Okay."), context,
                                     APIError("The mock provider did not respond."))
        self.assertEqual(result["speech"], "Shall we connect the two wires?")

    def test_follows_topic_change_instead_of_answering_own_lesson_question(self):
        question = "How many yellow gears are in the picture?"
        context = scene(slide={"active": True, "title": "Gears", "question": "Can you find the wheel?"},
                        history=[pupil_line(question, "question")],
                        pending={"question": question, "request": "Can you ask me a question?"})
        teacher = "This robot has three wheels."
        result, calls = self.check_voice(teacher, voice_proposal("I see three yellow gears."),
                                        context, {"speech": "Why does it need three wheels?"})
        self.assertEqual((result["speech"], result["actions"]), ("Why does it need three wheels?", []))
        self.assertEqual([name for name, _ in calls], ["realtime", "pupil_reply"])
        repair_scene = calls[1][1]["scene"]
        self.assertNotIn("pending", repair_scene)
        self.assertNotIn("question", repair_scene["slide"])
        self.assertEqual(repair_scene["history"], [pupil_line(question, "question")])

    def test_pupil_cannot_bounce_a_request_to_repeat_back_to_the_teacher(self):
        question = "Which wheel is bigger?"
        context = scene(history=[pupil_line(question, "question")])
        for reply in ("Could you repeat it?", "What did you say?", "Where is my desk?",
                      "Sorry, I mean the wheel."):
            result, calls = self.check_voice("I don't understand.", voice_proposal(reply),
                                             context, {"speech": "Can you say that again?"})
            self.assertEqual((result["speech"], result["actions"]), (question, []))
            self.assertTrue(result["repeat_previous"])
            self.assertEqual(calls, [("realtime", None)])

    def test_replay_is_limited_to_the_previous_question_and_same_pupil(self):
        question = "Which wheel should we use?"
        context = scene(history=[pupil_line(question, "question")])
        result, calls = self.check_voice("I don't understand.", voice_proposal("Which wheel?"), context)
        self.assertEqual(result["speech"], "Which wheel?")
        self.assertNotIn("repeat_previous", result)
        self.assertEqual(len(calls), 1)
        result, _ = self.check_voice("I don't understand.", voice_proposal(question), context)
        self.assertTrue(result["repeat_previous"])
        context["history"] = [pupil_line(question, "question", "max")]
        result, _ = self.check_voice("I don't understand.", voice_proposal("Okay."), context,
                                      {"speech": "Can I explain it?"})
        self.assertNotIn("repeat_previous", result)

    def test_uses_safe_reply_if_repair_repeats_the_old_topic(self):
        context = scene(history=[pupil_line("How many bolts are on the shelf?", "question")])
        result, calls = self.check_voice("Our robot can follow a line.", voice_proposal("There are four bolts."),
                                        context, {"speech": "I can see four bolts."})
        self.assertEqual((result["speech"], result["actions"]), ("Tell me more.", []))
        self.assertEqual(len(calls), 2)

    def test_incomplete_utterance_cannot_invent_a_topic_or_start_an_action(self):
        for words in ("How … your sensors.", "What our motors?", "Can you bring..."):
            result, calls = self.check_voice(words, voice_proposal("Which sensor do you mean?", [TAKE]))
            self.assertEqual((result["speech"], result["actions"]), ("Could you finish that?", []))
            self.assertTrue(result["incomplete"])
            self.assertEqual(calls, [("realtime", None)])
        result, calls = self.check_voice("Which … is bigger?", voice_proposal("The bigger one is green."),
                                        uncertain=True)
        self.assertTrue(result["uncertain"])
        self.assertEqual(calls, [("realtime", None)])

    def test_descriptions_and_repetition_are_not_commands(self):
        for words in ("A small battery.", "The blue box.", "I don't understand.", "Hi, everyone!"):
            result, _ = self.check_voice(words, voice_proposal("Okay.", [TAKE]),
                                         repair={"speech": "Can you show me?"})
            self.assertEqual(result["actions"], [])

    def test_pupil_greets_once(self):
        for reply in ("Ready.", "Hi, hello everyone!"):
            result, calls = self.check_voice("Hello, class!", voice_proposal(reply),
                                             repair={"speech": "Good morning!"})
            self.assertEqual(result["speech"], "Good morning!")
            self.assertEqual(len(calls), 2)

    def test_teacher_can_forbid_a_classroom_action(self):
        action = {"verb": "open", "object": "window", "target": ""}
        for words in ("Please don't open the window.", "Leo, do not open it.", "Never open it."):
            result, _ = self.check_voice(words, voice_proposal("All right.", [action]),
                                         repair=APIError("Service is temporarily busy."))
            self.assertEqual((result["actions"], result["speech"]), ([], "Okay, I won't."))
        result, calls = self.check_voice("Why don't you open the window?", voice_proposal("Okay.", [action]))
        self.assertEqual((result["actions"], len(calls)), ([action], 1))

    def test_naming_echo_uses_verified_classroom_state_without_retry(self):
        for noun, utterance, is_open, expected in (
                ("door", "Door.", False, "The door is closed."),
                ("window", "Big window!", True, "The window is open.")):
            context = scene(practice_goal="Name the object.",
                            targets=[{"id": noun, "openable": True, "open": is_open}])
            result, calls = self.check_voice(utterance, voice_proposal(utterance), context)
            self.assertEqual((result["speech"], result["actions"]), (expected, []))
            self.assertEqual(calls, [("realtime", None)])
            for reply in ("Shall I open it?", f"Which {noun}?"):
                result, _ = self.check_voice(utterance, voice_proposal(reply), context)
                self.assertEqual(result["speech"], reply)
            label = utterance.rstrip(".!")
            for reply in ("Which box do you mean?", "Which one?", f"{label} is the word.",
                          f"The word is {label}.", f"Yes, {label}."):
                result, calls = self.check_voice(utterance, voice_proposal(reply), context)
                self.assertEqual((result["speech"], result["actions"]), (expected, []))
                self.assertEqual(calls, [("realtime", None)])
        for context in (scene(), scene(practice_goal="Name it."),
                        scene(practice_goal="Name it.", targets=[{"id": "window", "openable": True}])):
            result, _ = self.check_voice("Window.", voice_proposal("Window."), context)
            self.assertEqual(result["speech"], "Window.")

    def test_single_words_do_not_authorize_actions_even_in_practice(self):
        context = scene(practice_words=["window", "door", "tool"])
        action = {"verb": "open", "object": "window", "target": ""}
        for words in ("hello", "window", "door", "tool"):
            with self.subTest(words=words):
                result, calls = self.check_voice(words, voice_proposal("Okay.", [action]), context,
                                                {"speech": "Can you tell me more?", "actions": [action]})
                self.assertEqual(result["actions"], [])
                self.assertEqual([name for name, _ in calls], ["realtime", "pupil_reply"])
        result, calls = self.check_voice("Open the window, please.", voice_proposal("Okay.", [action]), context)
        self.assertEqual(result["actions"], [action])
        self.assertEqual(calls, [("realtime", None)])

    def test_genuine_request_clarification_and_answer_are_preserved(self):
        question, request = "Which box do you mean?", "Take the box, please."
        result, calls = self.check_voice(request, voice_proposal(question))
        self.assertEqual((result["speech"], result["actions"]), (question, []))
        self.assertEqual(calls, [("realtime", None)])
        context = scene(pending={"question": question, "request": request},
                        history=[{"role": "teacher", "actor": "leo", "text": request}, pupil_line(question)])
        result, calls = self.check_voice("The red one.", voice_proposal("Okay.", [TAKE]), context)
        self.assertEqual(result["actions"], [TAKE])
        self.assertEqual(calls, [("realtime", None)])
        self.assertIn("pending", model_context(context))
        question, request = "Where should I put it?", "Put the red box somewhere nearby."
        context.update(pending={"question": question, "request": request},
                       history=[{"role": "teacher", "actor": "leo", "text": request}, pupil_line(question)])
        self.assertIn("pending", model_context(context))
        result, calls = self.check_voice("On my desk.", voice_proposal("Okay.", [PLACE]), context)
        self.assertEqual(result["actions"], [PLACE])
        self.assertEqual(calls, [("realtime", None)])

    def test_realtime_sends_short_current_context_and_keeps_interaction_details(self):
        context = scene(
            slide={"active": False, "description": "Closed slide", "question": "Old question?"},
            history=[pupil_line("Old topic.")] * 7 + [pupil_line("Can it move?", "question")],
            pointed={"id": "red_box", "position": [1, 0, 0]},
            students=[{"id": "leo", "visible_items": [], "position": [1, 0, 0]}],
            recent_event={"type": "action_result", "reason": "Old action outcome"},
            diagnostic_fixture="unused scene data",
        )
        stream = FakeSocket([updated(), committed(), response(voice_proposal("Good morning!")),
                             transcript("Good morning, Leo.")])
        with patch.object(realtime_voice, "RealtimeSocket", return_value=stream):
            realtime_voice.coordinate_voice("test-key", base64.b64decode(AUDIO), context)
        item = next(event["item"] for event in stream.sent if event["type"] == "conversation.item.create")
        scene_payload = json.loads(item["content"][0]["text"].split(": ", 1)[1])
        self.assertEqual(len(scene_payload["history"]), 4)
        self.assertEqual(scene_payload["history"][-1], pupil_line("Can it move?", "question"))
        self.assertEqual(scene_payload["pointed"], "red_box")
        self.assertEqual(scene_payload["students"], [{"id": "leo", "visible_items": []}])
        self.assertEqual(scene_payload["items"], context["items"])
        self.assertFalse({"diagnostic_fixture", "slide", "recent_event"} & scene_payload.keys())


if __name__ == "__main__":
    unittest.main()
