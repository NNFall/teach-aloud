"""Synthetic Godot scene records only. No lesson service or model."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from classroom_facts import placement_reply


def classroom(**event_changes):
    return {
        "active_student": "leo",
        "items": [
            {"id": "blue_box", "holder": "", "surface": "teacher_desk"},
            {"id": "red_box", "holder": "", "surface": "desk_2"},
            {"id": "motor", "holder": "", "surface": "desk_1"},
        ],
        "targets": [{"id": "teacher_desk", "placeable": True}, {"id": "desk_2", "placeable": True}],
        "pointed": "", "selected": "red_box",
        "recent_event": {"type": "action_result", "actor": "leo", "verb": "place",
                         "object": "blue_box", "target": "teacher_desk", "ok": True,
                         "reason": "", **event_changes},
    }


class PlacementTests(unittest.TestCase):
    def test_completed_placement_resolves_two_boxes_only_in_the_past(self):
        context = classroom()
        for ref in ("it", "the box", "the blue box", "the blue one", "the blue parts box"):
            self.assertEqual(placement_reply(f"where did you put {ref}?", context, "leo"),
                             "I put it on your desk.", ref)
        for words in ("where is it?", "where's the box?", "who has the box?"):
            self.assertEqual(placement_reply(words, context, "leo"), "", words)

    def test_actor_is_the_listener_not_the_previously_selected_student(self):
        context = classroom()
        for actor, words, expected in (
            ("leo", "did you put the blue box on my desk?", "Yes, I did."),
            ("leo", "who put the blue box on my desk?", "I did."),
            ("max", "who put the blue box on my desk?", "Leo did."),
            ("max", "where did leo place it?", "Leo put it on your desk."),
            ("max", "did leo put the box on my table?", "Yes, he did."),
            ("max", "where did you put it?", ""),
            ("leo", "did you put the red box on my desk?", ""),
            ("leo", "who put it on the floor?", ""),
        ):
            self.assertEqual(placement_reply(words, context, actor), expected, words)

    def test_prior_placement_and_current_location_can_differ(self):
        context = classroom()
        box = context["items"][0]
        box["surface"] = "desk_2"
        self.assertEqual(placement_reply("where is the blue box?", context, "leo"), "It's on desk two.")
        box["holder"] = "max"
        self.assertEqual(placement_reply("where is the blue box?", context, "leo"), "Max has it.")
        self.assertEqual(placement_reply("where did you put it?", context, "leo"), "I put it on your desk.")
        context = classroom(target="corner_1")
        context["items"][0]["surface"] = "floor"
        self.assertEqual(placement_reply("where did you put it?", context, "leo"), "I put it in the front left corner.")
        self.assertEqual(placement_reply("where's the blue box?", context, "leo"), "It's on the floor.")

    def test_holder_takes_priority_over_surface_even_when_plan_failed(self):
        context = classroom(ok=False)
        for holder, expected in (("teacher", "You have it."), ("leo", "I have it."),
                                 ("max", "Max has it."), ("", "No one is holding it.")):
            context["items"][1]["holder"] = holder
            for words in ("who has the red box?", "who's holding the red one?", "who is holding the red box"):
                self.assertEqual(placement_reply(words, context, "leo"), expected, words)

    def test_only_explicit_point_or_color_selects_a_box_in_the_present(self):
        context = classroom()
        for point in ("red_box", {"id": "red_box"}):
            context["pointed"] = point
            self.assertEqual(placement_reply("where is that box?", context, "leo"), "It's on desk two.")
            self.assertEqual(placement_reply("where is the blue box?", context, "leo"), "It's on your desk.")
            self.assertEqual(placement_reply("where did you put that box?", context, "leo"), "")
        context["pointed"] = "motor"
        self.assertEqual(placement_reply("where did you put it?", context, "leo"), "")
        self.assertEqual(placement_reply("where did you put the blue box?", context, "leo"), "I put it on your desk.")
        context["pointed"] = ""
        context["items"].pop(1)
        self.assertEqual(placement_reply("where is the box?", context, "leo"), "It's on your desk.")
        self.assertEqual(placement_reply("where is it?", context, "leo"), "")

    def test_failed_or_unrelated_events_do_not_prove_a_placement(self):
        for changes in ({"ok": False}, {"ok": 1}, {"ok": "true"}, {"actor": "teacher"}, {"actor": "max"},
                        {"object": "motor"}, {"target": "missing"}, {"target": []},
                        {"type": "teacher_action"}, {"verb": "give"}, {"verb": "take"}):
            context = classroom(**changes)
            self.assertEqual(placement_reply("where did you put the box?", context, "leo"), "", changes)
        context = classroom()
        context.pop("recent_event")
        self.assertEqual(placement_reply("who put the blue box on my desk?", context, "leo"), "")
        self.assertEqual(placement_reply("where is the blue box?", context, "leo"), "It's on your desk.")

    def test_no_guessing_from_malformed_records_or_other_questions(self):
        for box in ({"surface": "teacher_desk"}, {"holder": "unknown"}, {"holder": "", "surface": []}):
            context = {"items": [{"id": "blue_box", **box}]}
            self.assertEqual(placement_reply("where is the blue box?", context, "leo"), "")
        for words in ("put it on my desk", "where should you put it?", "who put the motor on my desk?",
                      "where did you put it and why?", "where is the green box?", "did you put it on my chair?"):
            self.assertEqual(placement_reply(words, classroom(), "leo"), "", words)


if __name__ == "__main__":
    unittest.main()
