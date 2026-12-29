"""Address changes during a live class. Entirely synthetic, no servers."""
import json
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import listener_context
from server import Lesson


def scene():
    return {
        "items": [{"id": "red_box", "holder": "teacher"}, {"id": "blue_box", "holder": ""}],
        "teacher_holding": "red_box", "targets": ["teacher_desk", "desk_1"],
        "active_student": "max", "holding": "motor", "visible_items": ["wheel"],
        "students": [{"id": "max", "holding": "motor", "visible_items": ["wheel"]},
                     {"id": "leo", "holding": "", "visible_items": ["blue_box"]}],
        "history": [{"role": "teacher", "text": "The red one."},
                    {"role": "student", "actor": "max", "text": "Okay."}],
    }


class MockAPI:
    def __init__(self, answer):
        self.calls = []
        self.answer = answer

    def structured_response(self, name, instructions, schema, body, image):
        self.calls.append((name, json.loads(body)["scene"]))
        return self.answer


ORDER = "Leo, take the blue box and put it on my desk."
TAKE = {"verb": "take", "object": "blue_box", "target": ""}
PLACE = {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
PROPOSAL = {"speech": "Okay.", "actions": [TAKE, PLACE]}


class LiveClassTests(unittest.TestCase):
    def test_change_pupil_mid_conversation(self):
        for result in [{"speech": "I’m Max, not Leo.", "actions": []},
                       {"speech": "Okay.", "actions": [TAKE]},
                       {"speech": "Okay.", "actions": [TAKE, {**PLACE, "target": "desk_1"}]}]:
            with self.subTest(result=result):
                api = MockAPI(PROPOSAL)
                answer = Lesson(api).voice_result((result, ORDER, False), scene(), None, time.monotonic())
                self.assertEqual((answer["actor"], answer["actions"]), ("leo", [TAKE, PLACE]))
                self.assertEqual(len(api.calls), 1)
                name, context = api.calls[0]
                self.assertEqual((name, context["active_student"]), ("pupil_turn", "leo"))
                self.assertNotEqual(context.get("holding"), "motor")
                self.assertNotIn("pending", context)

    def test_no_unintended_second_round(self):
        for words in (ORDER, "Leo, can you please pick up the blue box and then put it on my desk?"):
            api = MockAPI({})
            result = Lesson(api).voice_result((PROPOSAL, words, False), scene(), None, time.monotonic())
            self.assertEqual(result["actions"], [TAKE, PLACE])
            self.assertEqual(api.calls, [])

    def test_bad_second_plan_executes_nothing(self):
        for actions in [[TAKE], [TAKE, PLACE, TAKE], [{**TAKE, "object": "red_box"}, PLACE]]:
            api = MockAPI({"speech": "Done.", "actions": actions})
            start = {"actions": [], "speech": "I'm not Leo."}
            result = Lesson(api).voice_result((start, ORDER, False), scene(), None, time.monotonic())
            self.assertEqual(len(api.calls), 1)
            self.assertFalse(result["actions"])
            self.assertNotIn("Max", result["speech"])
            self.assertNotEqual(result["speech"], "Done.")

    def test_unreliable_or_descriptive_input_cannot_trigger_replanning(self):
        for words, uncertain in [(ORDER, True), ("Leo, I take the blue box and put it on my desk.", False),
                                 ("Leo, don't take the blue box and put it on my desk.", False)]:
            api = MockAPI(PROPOSAL)
            result = Lesson(api).voice_result(({"speech": "I see.", "actions": []}, words, uncertain),
                                               scene(), None, time.monotonic())
            self.assertFalse(result["actions"])
            self.assertFalse(api.calls)

    def test_no_switch_on_a_mention_and_no_cross_pupil_shortcuts(self):
        initial = scene()
        initial["pending"] = {"question": "Which one?", "request": "Give me a box."}
        self.assertIs(listener_context("Leo is holding a box.", initial), initial)
        self.assertIs(listener_context("Hello, Leo and Max!", initial), initial)
        current = listener_context("Hello, Leo!", initial)
        self.assertEqual(current["active_student"], "leo")
        self.assertEqual(current["holding"], "")
        self.assertEqual(current["visible_items"], ["blue_box"])
        self.assertNotIn("pending", current)
        self.assertEqual(initial["active_student"], "max")
        self.assertIn("pending", initial)

    def test_role_conflict_in_conversation_can_only_repair_speech(self):
        api = MockAPI({"speech": "I'm Leo.", "actions": [TAKE]})
        reply = {"speech": "I'm Max, not Leo.", "actions": []}
        result = Lesson(api).voice_result((reply, "Leo, what's your name?", False),
                                           scene(), None, time.monotonic())
        self.assertEqual((result["speech"], result["actions"]), ("I'm Leo.", []))
        self.assertEqual([call for call, _ in api.calls], ["pupil_reply"])

    def test_text_addresses_the_new_listener_on_first_request(self):
        api = MockAPI(PROPOSAL)
        result = Lesson(api).turn({"text": ORDER, "context": scene()})
        self.assertEqual(len(api.calls), 1)
        self.assertEqual(api.calls[0][1]["active_student"], "leo")
        self.assertEqual(result["actions"], [TAKE, PLACE])

    def test_explicit_handoff_after_repetition_is_not_a_placement(self):
        for phrase in ("The red one.", "Red.", "Max, bring me the red box, please."):
            api = MockAPI({})
            context = scene()
            context["teacher_holding"] = ""
            context["items"][0]["holder"] = ""
            context["holding"] = ""
            context["pending"] = {"question": "Which one?", "request": "Max, bring me the box please."}
            context["history"] = [{"role": "teacher", "text": context["pending"]["request"]},
                                  {"role": "student", "actor": "max", "text": "Which one?"}]
            context["targets"].append({"id": "teacher", "placeable": False})
            plan = [{**TAKE, "object": "red_box"}, {**PLACE, "object": "red_box", "target": "teacher"}]
            data = {"speech": "Okay.", "actions": plan}
            result = Lesson(api).voice_result((data, phrase, False), context, None, time.monotonic())
            self.assertFalse(api.calls)
            self.assertEqual(result["actions"], [plan[0], {**plan[1], "verb": "give"}])
            self.assertEqual(plan[1]["verb"], "place")

    def test_people_and_non_placeable_targets_are_not_surfaces(self):
        from dialogue import allowed_actions
        context = scene()
        context["targets"] += [{"id": "teacher"}, {"id": "leo"}, {"id": "robot_lab", "placeable": False}]
        for target in ("teacher", "leo", "robot_lab"):
            self.assertFalse(allowed_actions([TAKE, {**PLACE, "target": target}], context))

    def test_window_station_and_unrequested_actions(self):
        from dialogue import model_context
        context = scene()
        context["targets"].append({"id": "window", "openable": True, "open": True})
        proposal = {"speech": "Okay.", "actions": [{"verb": "close", "object": "window", "target": ""}]}
        api = MockAPI({})
        for degrees, draft, question, expected in (
                (23, False, "Leo, what's the temperature?", "It's 23 degrees."),
                (17, True, "Max, are you cold?", "Yes, I feel cold."),
                (17, True, "Why is it so cold in here?", "The window is open."),
                (21, True, "Can you feel a breeze?", "I feel a breeze."),
                (17, False, "Why is it so cold in here?", "It's still warming up."),
                (20, False, "Is there a draft?", "The air is still.")):
            context["room_air"] = {"temperature_c": degrees, "draft": draft, "extra": "ignore"}
            answer = Lesson(api).voice_result((proposal, question, False), context, None, time.monotonic())
            self.assertEqual((answer["speech"], answer["actions"]), (expected, []))
            self.assertNotIn("extra", model_context(context)["room_air"])
        for bad in (None, {}, {"temperature_c": 60, "draft": True},
                    {"temperature_c": 19, "draft": 1}, {"temperature_c": "20", "draft": False}):
            self.assertNotIn("room_air", model_context({**context, "room_air": bad}))
        self.assertFalse(api.calls)
