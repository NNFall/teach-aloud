"""Grounded tablet conversations and allowed plan tests with synthetic scene data."""
import json
import sys
import time
import unittest
from itertools import combinations
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import allowed_actions, model_context, one_phrase, pupil_question, turn_result
from realtime_voice import _attempt_turn, _UncertainRecognition
from robot_assembly import PARTS
from server import Lesson


LEFT = {"verb": "attach", "object": "left_wheel", "target": ""}
RIGHT = {**LEFT, "object": "right_wheel"}
REMOVE = {"verb": "remove", "object": "sensor", "target": ""}
TAKE = {"verb": "take", "object": "wheel", "target": ""}
ORDER = "Max, attach the left wheel."


def classroom(installed=(), pointed="", **changes):
    return {
        "active_student": "leo", "pupil_handoff": True,
        "students": [{"id": "leo", "holding": ""}, {"id": "max", "holding": "motor"}],
        "items": ["wheel", "red_box", "blue_box", "motor"], "targets": ["robot_lab", "window"],
        "pointed": "wheel", "teacher_holding": "blue_box", "showing": True,
        "slide": {"active": False}, "history": [],
        "robot_assembly": {"installed": list(installed), "pointed": pointed, "busy": False, **changes},
    }


class FixtureAPI:
    def __init__(self, *steps):
        self.steps = iter(steps)
        self.calls = []

    def structured_response(self, name, instructions, schema, body, image):
        self.calls.append((name, json.loads(body)["scene"]))
        return {"speech": "I picked it up.", "actor": "leo", "actions": next(self.steps)}


def voice(words, context, steps, api=None, uncertain=False):
    proposal = {"actor": "leo", "speech": "I attached it.", "actions": steps}
    return Lesson(api or FixtureAPI()).voice_result((proposal, words, uncertain), context, None, time.monotonic())


class AssemblyTests(unittest.TestCase):
    def test_exact_actions_and_spoken_listener_agree_on_text_and_voice(self):
        for words, step, actor in (
                (ORDER, LEFT, "max"),
                ("Could you install the wheel on the left, Max?", LEFT, "max"),
                ("Max, put the left wheel on the robot.", LEFT, "max"),
                ("Leo, attach the right wheel to the robot.", RIGHT, "leo"),
                ("Leo, remove the sensor.", REMOVE, "leo"),
                ("Can you take the sensor off the robot?", REMOVE, "leo"),
                ("Max, please detach this part.", REMOVE, "max"),
                ("Leo, insert the battery.", {**LEFT, "object": "battery"}, "leo")):
            context, api = classroom(["sensor"], "sensor"), FixtureAPI([step])
            typed = Lesson(api).turn({"text": words, "context": context})
            spoken = voice(words, context, [step])
            self.assertEqual(typed, spoken, words)
            self.assertEqual((spoken["actor"], spoken["actions"], spoken["speech"]), (actor, [step], "Okay."), words)
            self.assertEqual(api.calls[0][1]["active_student"], actor)
            self.assertEqual(len(api.calls), 1)

    def test_which_wheel_requires_current_pupil_question_and_exact_side(self):
        words = "Max, attach the wheel."
        for steps in ([], [LEFT], [TAKE], [RIGHT]):
            first = voice(words, classroom(), steps)
            self.assertEqual((first["actor"], first["speech"], first["actions"]), ("max", "Which wheel?", []))
        context = classroom()
        context.update(active_student="max", pending={"request": words, "question": "Which wheel?"},
                       history=[{"role": "teacher", "actor": "max", "text": words},
                                {"role": "student", "actor": "max", "text": "Which wheel?"}])
        for answer in ("The left one.", "Left.", "The left wheel, please.", "Max, the left one."):
            result = voice(answer, context, [LEFT])
            self.assertEqual((result["actor"], result["actions"]), ("max", [LEFT]), answer)
        for answer in ("Leo, the left one.", "Yes.", "The battery.", "The right one.", "Tell me about the sensor."):
            self.assertFalse(turn_result({"actions": [LEFT]}, answer, context)["actions"], answer)
        context["history"].append({"role": "student", "actor": "max", "mode": "question", "text": "Which wheel?"})
        self.assertFalse(turn_result({"actions": [LEFT]}, "The left one.", context)["actions"])

    def test_busy_installed_or_unidentified_returns_a_short_honest_line(self):
        for words, context, speech in (
                (ORDER, classroom(busy=True), "Please wait a moment."),
                (ORDER, classroom(["left_wheel"]), "The left wheel is already attached."),
                ("Remove the sensor.", classroom(), "The sensor is already off."),
                ("Attach it.", classroom(), "Which part?"),
                ("Install this wheel.", classroom(pointed="sensor"), "Which wheel?"),
                ("Attach the wheel.", classroom(["right_wheel"]), "Which wheel?"),
                ("Remove the motor.", classroom(), "I can't change that part."),
                ("Attach the left wheel and the battery.", classroom(), "Please ask for one part at a time.")):
            result = voice(words, context, [LEFT])
            self.assertEqual((result["speech"], result["actions"]), (speech, []), words)
        self.assertEqual(voice("Attach this wheel.", classroom(pointed="right_wheel"), [RIGHT])["actions"], [RIGHT])
        self.assertEqual(voice("Attach the left wheel.", classroom(pointed="right_wheel"), [LEFT])["actions"], [LEFT])

    def test_grounded_information_replaces_hallucinated_actions(self):
        context = classroom(["left_wheel", "battery"], "sensor")
        for words, speech in (
                ("What am I pointing at?", "It's the sensor."),
                ("Leo, what part is this?", "It's the sensor."),
                ("What is this part called?", "It's the sensor."),
                ("Is it installed?", "The sensor is missing."),
                ("Is the battery in?", "The battery is attached."),
                ("Is the right wheel attached?", "The right wheel is missing."),
                ("Are both wheels on?", "The left wheel is attached."),
                ("Which wheel is missing?", "The right wheel is missing."),
                ("Which wheel do we still need?", "The right wheel is missing."),
                ("How many wheels are installed?", "One wheel is attached."),
                ("How many parts are missing?", "Two parts are missing."),
                ("What have we installed?", "The left wheel and the battery are attached."),
                ("What is installed on the robot?", "The left wheel and the battery are attached."),
                ("Which parts are still missing?", "The right wheel and the sensor are missing."),
                ("What else do we need?", "The right wheel and the sensor are missing."),
                ("What is the robot missing?", "The right wheel and the sensor are missing."),
                ("Is the robot ready?", "The right wheel and the sensor are missing.")):
            result = voice(words, context, [RIGHT])
            self.assertEqual((result["speech"], result["actions"]), (speech, []), words)
        self.assertEqual(voice("What's this?", classroom(), [LEFT])["speech"], "Which part?")
        self.assertEqual(voice("What's missing?", classroom(PARTS), [LEFT])["speech"], "Nothing is missing.")
        for words in ("Is it ready?", "Is the robot ready to start?", "Can we start it?"):
            self.assertEqual(voice(words, classroom(PARTS), [])["speech"], "Yes, it's ready.")
            self.assertEqual(voice(words, classroom(PARTS, busy=True), [])["speech"], "Please wait a moment.")
        self.assertEqual(voice("Start the robot.", classroom(PARTS), [REMOVE])["speech"],
                         "Only you can use those controls.")

    def test_every_configuration_checks_state_and_fits_one_short_line(self):
        for size in range(len(PARTS) + 1):
            for parts in combinations(PARTS, size):
                context = classroom(parts)
                for question in ("What's missing?", "What's attached?", "How many parts are installed?"):
                    response = voice(question, context, [TAKE])
                    self.assertFalse(response["actions"])
                    self.assertEqual(one_phrase(response["speech"], ""), response["speech"])
                for part in PARTS:
                    attach = {**LEFT, "object": part}
                    remove = {**REMOVE, "object": part}
                    self.assertEqual(bool(allowed_actions([attach], context)), part not in parts)
                    self.assertEqual(bool(allowed_actions([remove], context)), part in parts)

    def test_no_session_no_exercise_and_no_confusion_with_track_room_or_slide(self):
        context = classroom(["battery"], "sensor", extra="ignore")
        compact = model_context(context)
        self.assertEqual(compact["robot_assembly"], {"installed": ["battery"], "pointed": "sensor", "busy": False})
        for key in ("pointed", "teacher_holding", "items", "robot_demo", "slide", "pupil_handoff"):
            self.assertNotIn(key, compact)
        for steps in ([TAKE], [LEFT, RIGHT], [LEFT, TAKE], [{**LEFT, "object": "wheel"}],
                      [{**LEFT, "object": "left wheel"}], [{**LEFT, "target": "robot_lab"}]):
            self.assertFalse(allowed_actions(steps, context))
        for state in (None, {}, {"installed": []}, {"installed": [], "busy": 1},
                      {"installed": ["wheel"], "busy": False}, {"installed": ["sensor", "sensor"], "busy": False},
                      {"installed": [], "pointed": "wheel", "busy": False}, {"installed": [[]], "busy": False}):
            bad = {**context, "robot_assembly": state}
            self.assertNotIn("robot_assembly", model_context(bad))
            self.assertFalse(allowed_actions([LEFT], bad))
        demo = {**context, "robot_demo": {"battery_installed": False}}
        self.assertFalse(allowed_actions([LEFT], demo))
        demo.pop("robot_assembly")
        self.assertFalse(allowed_actions([LEFT], demo))
        self.assertEqual(voice("Is the battery in?", demo, [LEFT])["speech"], "There's no battery.")
        for plan in ([TAKE], [LEFT], []):
            rejected = voice(ORDER, demo, plan)
            self.assertEqual((rejected["speech"], rejected["actions"]), ("I need the assembly screen.", []))
        demo.pop("robot_demo")
        self.assertFalse(allowed_actions([LEFT], demo))
        self.assertEqual(allowed_actions([TAKE], demo), [TAKE])
        self.assertEqual(voice("Take the wheel.", demo, [TAKE])["actions"], [TAKE])

    def test_unreliable_input_conversation_and_descriptions_cannot_change_build(self):
        context = classroom(pointed="left_wheel")
        for words in ("Max, do not attach the left wheel.", "What if I attach it?", "How do I attach it?",
                      "Max attached the left wheel.", "I will attach this.", "The left one.",
                      "Max, attach the left wheel...", "What do you think?", "Attach the sensor or the left wheel."):
            self.assertFalse(turn_result({"actions": [LEFT]}, words, context)["actions"], words)
        self.assertFalse(voice(ORDER, context, [LEFT], uncertain=True)["actions"])

    def test_voice_retry_cannot_reverse_side_part_or_operation(self):
        for earlier in ("Max, attach the right wheel.", "Max, attach the sensor.", "Max, don't attach the left wheel.",
                        "Max, take the left wheel off.", "Max, remove the left wheel."):
            def attempt(number, _timeout):
                if number == 1:
                    raise _UncertainRecognition("low_confidence", earlier)
                return {"actions": [LEFT]}, ORDER, False

            data, transcript, uncertain = _attempt_turn(classroom(), 10, time.monotonic() + 24, attempt)
            self.assertEqual((data["actions"], transcript, uncertain), ([], "", True), earlier)

    def test_wrong_side_extra_or_missing_step_retried_only_once(self):
        for plan in ([], [RIGHT], [TAKE], [LEFT, TAKE], [LEFT, RIGHT], [{**LEFT, "verb": "remove"}]):
            api = FixtureAPI(plan)
            result = voice(ORDER, classroom(), plan, api)
            self.assertEqual((result["actions"], result["speech"]), ([], "Could you say that again?"))
            self.assertEqual([call for call, _ in api.calls], ["pupil_turn"])
        api = FixtureAPI([LEFT])
        self.assertEqual(voice(ORDER, classroom(), [RIGHT], api)["actions"], [LEFT])

    def test_only_confirmed_past_actions_can_be_claimed(self):
        event = {"type": "action_result", "actor": "max", "ok": True, **LEFT}
        context = {**classroom(["left_wheel"]), "recent_event": event}
        self.assertEqual(voice("Max, what did you just attach?", context, [RIGHT])["speech"], "I attached the left wheel.")
        self.assertEqual(voice("What did Max install?", context, [RIGHT])["speech"], "Max attached the left wheel.")
        for bad in (None, {**event, "ok": False}, {**event, "ok": 1}, {**event, "object": "battery"},
                    {**event, "actor": "teacher"}, {**event, "type": "other"}):
            context["recent_event"] = bad
            self.assertEqual(voice("What did Max install?", context, [RIGHT])["speech"], "I'm not sure.")

    def test_pupil_questions_stay_on_the_tablet_and_avoid_recent_duplicates(self):
        context = classroom(["sensor"], "sensor")
        for _ in range(5):
            question = pupil_question("How fast is the robot moving?", context)
            self.assertTrue(question.endswith("?"))
            self.assertNotIn("moving", question)
            self.assertNotIn(question, [row["text"] for row in context["history"]])
            context["history"].append({"role": "student", "mode": "question", "text": question})
