"""Synthetic exchanges between classmates. No network, speech synthesis or credentials."""
import json
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import addressed_pupil, allowed_actions, model_context, turn_result
from realtime_voice import _reference_conflict
from server import Lesson


TAKE = {"verb": "take", "object": "blue_box", "target": ""}
GIVE = {"verb": "give", "object": "blue_box", "target": "max"}
BACK = {**GIVE, "target": "leo"}
ORDER = "Leo, give the blue box to Max."
EVENT = {"type": "action_result", "actor": "leo", "ok": True, **GIVE}


def classroom(leo="", max_="", teacher="", **changes):
    hands = {"leo": leo, "max": max_, "teacher": teacher}
    items = [{"id": item, "holder": next((key for key, held in hands.items() if held == item), "")}
             for item in ("red_box", "blue_box", "motor", "cube", "board_chip")]
    items[-1]["aliases"] = ["Arduino board", "circuit board"]
    return {
        "pupil_handoff": True, "active_student": "max", "holding": hands[changes.get("active_student", "max")],
        "teacher_holding": teacher,
        "items": items, "students": [{"id": key, "holding": hands[key]} for key in ("leo", "max")],
        "pointed": "", "targets": ["teacher_desk", "teacher", "leo", "max"], **changes,
    }


def clarify(request, question):
    return classroom(active_student="leo", pending={"request": request, "question": question},
                     history=[{"role": "teacher", "actor": "leo", "text": request},
                              {"role": "student", "actor": "leo", "text": question}])


class FixtureAPI:
    def __init__(self, *steps):
        self.steps = iter(steps)
        self.calls = []

    def structured_response(self, name, instructions, schema, body, image):
        self.calls.append((name, json.loads(body)["scene"]))
        return {"speech": "I gave it to him.", "actor": "max", "actions": next(self.steps)}


def voice(words, context, steps, api=None, uncertain=False):
    proposal = {"actor": "max", "speech": "It's done.", "actions": steps}
    return Lesson(api or FixtureAPI()).voice_result((proposal, words, uncertain), context, None, time.monotonic())


class HandoffTests(unittest.TestCase):
    def test_speaker_and_recipient_have_different_roles_in_both_channels(self):
        for words in (ORDER, "Give Max the blue box, Leo.", "Leo, hand Max the blue one.",
                      "Leo, can you please pass the blue box to Max?",
                      "Leo, pick up the blue box and give it to Max."):
            api = FixtureAPI([TAKE, GIVE])
            typed = Lesson(api).turn({"text": words, "context": classroom()})
            spoken = voice(words, classroom(), [TAKE, GIVE])
            self.assertEqual(typed, spoken, words)
            self.assertEqual((spoken["actor"], spoken["actions"], spoken["speech"]),
                             ("leo", [TAKE, GIVE], "Okay."), words)
            self.assertEqual(api.calls[0][1]["active_student"], "leo")
            self.assertIs(api.calls[0][1]["pupil_handoff"], True)
            self.assertEqual(len(api.calls), 1)

    def test_recipient_does_not_pick_up_the_box_twice(self):
        scene = classroom(max_="blue_box", active_student="leo", recent_event=EVENT)
        order = "Max, please put it on my desk."
        place = {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
        for steps in ([TAKE, place], [place]):
            reply = voice(order, scene, steps)
            self.assertEqual((reply["actor"], reply["actions"]), ("max", [place]))
        self.assertEqual(voice("Max, give it back.", scene, [TAKE, BACK])["actions"], [BACK])
        for bad in ([TAKE], [{**place, "object": "red_box"}], [TAKE, {**place, "object": "red_box"}]):
            self.assertFalse(turn_result({"actions": bad}, order, scene)["actions"])
        self.assertEqual(allowed_actions([TAKE, place], classroom()), [TAKE, place])
        self.assertEqual(allowed_actions([TAKE], classroom(max_="blue_box")), [TAKE])

    def test_holding_skips_take_and_local_names_can_resolve_other_items(self):
        self.assertEqual(voice(ORDER, classroom(leo="blue_box"), [GIVE])["actions"], [GIVE])
        context = classroom(pointed={"id": "blue_box"})
        for words in ("Leo, give this box to Max.", "Leo, give the box to Max.", "Leo, pass that to Max."):
            self.assertEqual(voice(words, context, [TAKE, GIVE])["actions"], [TAKE, GIVE])
        for label, item in (("motor", "motor"), ("Arduino board", "board_chip"), ("cube", "cube")):
            steps = [{**step, "object": item} for step in (TAKE, GIVE)]
            self.assertEqual(voice(f"Leo, pass the {label} to Max.", classroom(), steps)["actions"], steps)

    def test_ambiguous_request_waits_and_only_the_same_pupil_can_use_the_answer(self):
        words = "Leo, give the box to Max."
        for steps in ([], [TAKE], [TAKE, GIVE]):
            result = voice(words, classroom(selected="blue_box"), steps)
            self.assertEqual((result["speech"], result["actions"]), ("Which one?", []))
        context = clarify(words, "Which one?")
        result = voice("The blue one.", context, [TAKE, GIVE])
        self.assertEqual((result["actor"], result["actions"]), ("leo", [TAKE, GIVE]))
        for answer in ("Max, the blue one.", "Yes.", "The other one."):
            self.assertFalse(turn_result({"actions": [TAKE, GIVE]}, answer, context)["actions"], answer)
        context["history"].append({"role": "student", "actor": "leo", "text": "What is that?"})
        self.assertFalse(turn_result({"actions": [TAKE, GIVE]}, "The blue one.", context)["actions"])

    def test_name_in_response_to_who_is_not_a_new_speaker(self):
        words = "Leo, pass the blue box."
        result = voice(words, classroom(), [TAKE, GIVE])
        self.assertEqual((result["speech"], result["actions"]), ("Who should I give it to?", []))
        context = clarify(words, result["speech"])
        for answer in ("Max.", "To Max.", "Max, please."):
            reply = voice(answer, context, [TAKE, GIVE])
            self.assertEqual((reply["actor"], reply["actions"]), ("leo", [TAKE, GIVE]), answer)
        self.assertEqual(addressed_pupil("Max.", {"active_student": "leo"}), "max")

    def test_return_without_recipient_needs_matching_confirmed_exchange_and_holder(self):
        context = classroom(max_="blue_box", active_student="leo", recent_event={**EVENT, "other": "ignore"})
        for phrase in ("Max, pass it back to Leo.", "Max, give it back.", "Max, pass it back, please."):
            result = voice(phrase, context, [BACK])
            self.assertEqual((result["actor"], result["actions"]), ("max", [BACK]))
        self.assertEqual(model_context(context)["recent_event"], EVENT)
        for change in ({"ok": False}, {"ok": 1}, {"verb": "take"}, {"target": "leo"},
                       {"type": "teacher_action"}, {"object": "red_box"}, {"object": []}):
            stale = {**context, "recent_event": {**EVENT, **change}}
            result = voice("Max, give it back.", stale, [BACK])
            self.assertEqual((result["speech"], result["actions"]), ("Who should I give it to?", []))
            self.assertNotEqual(model_context(stale).get("recent_event", {}).get("type"), "action_result")
        empty = classroom(recent_event=EVENT)
        self.assertFalse(voice("Max, give it back.", empty, [TAKE, BACK])["actions"])

    def test_the_current_holder_not_a_stale_event_or_proposed_action_answers(self):
        context = classroom(max_="blue_box", recent_event=EVENT)
        for words, actor, line in (
                ("Leo, who has the blue box now?", "leo", "Max has it."),
                ("Who has the box now?", "max", "I have it."),
                ("Max, who's holding it now?", "max", "I have it."),
                ("Leo, who's got it?", "leo", "Max has it."),
                ("Leo, does Max have the blue one?", "leo", "Max has it."),
                ("Leo, who has the red box?", "leo", "No one is holding it.")):
            reply = voice(words, context, [BACK])
            self.assertEqual((reply["actor"], reply["speech"], reply["actions"]), (actor, line, []), words)
        for owner, expected in (("leo", "I have it."), ("teacher", "You have it."), ("", "No one is holding it.")):
            context["items"][1]["holder"] = owner
            result = voice("Leo, who has the blue box now?", context, [BACK])
            self.assertEqual(result["speech"], expected)

    def test_past_giver_or_recipient_requires_evidence_of_a_completed_exchange(self):
        context = classroom(max_="blue_box", recent_event=EVENT)
        for words, expected in (("Who gave you the blue box?", "Leo did."),
                                ("Who gave it to you?", "Leo did."),
                                ("Leo, who passed it to Max?", "I did."),
                                ("Leo, who did you give it to?", "Max."),
                                ("Who did Leo give the blue box to?", "Me."),
                                ("Who passed you the red box?", "I'm not sure.")):
            reply = voice(words, context, [BACK])
            self.assertEqual((reply["speech"], reply["actions"]), (expected, []), words)
        context["recent_event"] = {**EVENT, "ok": False}
        self.assertEqual(voice("Who gave it to you?", context, [])["speech"], "I'm not sure.")

    def test_hands_busy_self_or_absent_and_old_client_never_take_first(self):
        busy = classroom()
        busy["students"][1]["busy"] = True
        for context, expected in (
                (classroom(max_="motor"), "Max's hands are full."),
                (classroom(leo="motor"), "My hands are full."),
                (classroom(max_="blue_box"), "Max has it."),
                (classroom(teacher="blue_box"), "You have it."),
                (classroom(students=[]), "I can't find them."),
                (busy, "Max is busy.")):
            result = voice(ORDER, context, [TAKE, GIVE])
            self.assertEqual((result["speech"], result["actions"]), (expected, []))
        self.assertFalse(voice("Max, pass the blue box to Max.", classroom(), [TAKE, GIVE])["actions"])
        for flag in (1, "true", None, False):
            context = classroom(pupil_handoff=flag, active_student="leo")
            self.assertNotIn("pupil_handoff", model_context(context))
            self.assertFalse(allowed_actions([TAKE, GIVE], context))
            self.assertFalse(voice(ORDER, context, [TAKE])["actions"])
        old = classroom()
        old.pop("pupil_handoff")
        self.assertFalse(voice(ORDER, old, [TAKE, GIVE])["actions"])
        teacher = [TAKE, {**GIVE, "target": "teacher"}]
        self.assertEqual(voice("Leo, give me the blue box.", old, teacher)["actions"], teacher)

    def test_bad_snapshot_cannot_authorize_a_handoff(self):
        duplicated = classroom()
        duplicated["items"].insert(0, {"id": "blue_box", "holder": "teacher"})
        unknown = classroom()
        unknown["items"][1]["holder"] = ["leo"]
        missing = classroom()
        missing["students"][0]["holding"] = "blue_box"
        conflicting = classroom(leo="blue_box")
        conflicting["students"][0]["holding"] = "motor"
        for context in (duplicated, unknown, missing, conflicting):
            self.assertFalse(voice(ORDER, context, [TAKE, GIVE])["actions"])
        duplicate_student = classroom()
        duplicate_student["students"].append({"id": "max", "holding": ""})
        self.assertFalse(voice(ORDER, duplicate_student, [TAKE, GIVE])["actions"])

    def test_only_complete_matching_plan_can_survive_one_retry(self):
        for plan in ([], [TAKE], [GIVE], [TAKE, BACK], [TAKE, {**GIVE, "target": "teacher"}],
                     [{**TAKE, "object": "red_box"}, GIVE], [TAKE, GIVE, TAKE]):
            api = FixtureAPI(plan)
            reply = voice(ORDER, classroom(), plan, api)
            self.assertEqual((reply["actions"], reply["speech"]), ([], "Could you say that again?"))
            self.assertEqual(len(api.calls), 1)
            self.assertEqual(api.calls[0][1]["active_student"], "leo")
        api = FixtureAPI([TAKE, GIVE])
        self.assertEqual(voice(ORDER, classroom(), [TAKE], api)["actions"], [TAKE, GIVE])
        self.assertEqual(len(api.calls), 1)

    def test_conversation_or_unreliable_input_cannot_authorize_exchange(self):
        self.assertTrue(_reference_conflict("Leo, don't give the blue box to Max.", ORDER))
        for words in ("Max passed the box to Leo.", "Who should give it to Max?",
                      "Leo, do not pass it to Max.", "I will give Max the box.", "I am handing Leo the box.",
                      "Leo, give the blue box to Max...", "I like the motor.", "The blue one."):
            self.assertFalse(turn_result({"actions": [TAKE, GIVE]}, words, classroom())["actions"], words)
        for words in ("Max passed it to Leo.", "I'm giving Max the box.", "Leo handed me the box."):
            self.assertFalse(turn_result({"actions": [TAKE]}, words, classroom())["actions"], words)
        self.assertFalse(voice(ORDER, classroom(), [TAKE, GIVE], uncertain=True)["actions"])
