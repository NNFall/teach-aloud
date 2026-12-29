"""Fictional classroom scenes. No recordings, services or model credentials."""
import json
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ai"))

from dialogue import addressed_pupil, model_context, one_phrase, pupil_question, turn_result
from server import Lesson


TAKE = {"verb": "take", "object": "red_box", "target": ""}
OPEN = {"verb": "open", "object": "door", "target": ""}
DEMO = {"state": "running", "route": "left", "speed": "slow", "lamp": "green",
        "motion": "forward", "destination": "blue", "turned": False,
        "at_finish": False, "battery_installed": True}


def classroom(**changes):
    return {
        "active_student": "leo",
        "items": [{"id": "blue_box", "holder": "teacher"}, "red_box", "motor"],
        "targets": [{"id": "door", "openable": True, "open": False},
                    {"id": "window", "openable": True, "open": True}, "teacher_desk"],
        "teacher_holding": "blue_box", "showing": True, "pointed": "red_box",
        "students": [{"id": "leo", "holding": "", "visible_items": ["red_box", "blue_box"]},
                     {"id": "max", "holding": "motor", "visible_items": ["motor"]}],
        "visible_items": ["blue_box", "red_box"],
        **changes,
    }


def pupil(text, actor="leo", mode="cloud"):
    return {"role": "student", "text": text, "actor": actor, "mode": mode}


class FixtureAPI:
    def __init__(self, *responses):
        self.calls = []
        self.responses = iter(responses)

    def structured_response(self, name, instructions, schema, text, image):
        self.calls.append((name, json.loads(text)))
        return next(self.responses)


class ClassroomTests(unittest.TestCase):
    def check_fact(self, text, expected, context=None, actor="leo"):
        api = FixtureAPI()
        # A mistaken model proposes a valid action and gives an incorrect fact.
        proposal = {"actor": "max", "speech": "It's red.", "actions": [OPEN]}
        result = Lesson(api).voice_result((proposal, text, False), context or classroom(), None, time.monotonic())
        self.assertEqual((result["speech"], result["actions"], result["actor"]), (expected, [], actor), text)
        self.assertEqual(one_phrase(result["speech"], ""), expected)
        self.assertEqual(api.calls, [])

    def test_sight_depends_on_actual_listener_even_after_switching_by_voice(self):
        self.check_fact("What am I showing you?", "It's a blue box.")
        self.check_fact("What am I pointing at?", "It's a red box.")
        self.check_fact("What's in my hand?", "It's a blue box.")
        self.check_fact("What do I have in my hand?", "It's a blue box.")
        self.check_fact("Hey Max, can you see what I am holding?", "I can't see it.", actor="max")
        self.check_fact("Max, what am I holding?", "I can't see it.", actor="max")
        self.check_fact("Can you see the blue box, Max?", "I can't see it.", actor="max")
        self.check_fact("Max, what are you holding?", "It's a motor.", actor="max")
        self.check_fact("What is Max holding?", "I can't see it.")
        self.check_fact("Leo, what is this?", "It's a blue box.")
        self.check_fact("What is this?", "It's a red box.", classroom(showing=False))
        self.check_fact("What am I holding?", "Your hands are empty.", classroom(teacher_holding=""))
        self.check_fact("What am I holding?", "I can't see it.", classroom(students=[{"id": "leo", "visible_items": []}]))

    def test_clear_meaning_with_missing_grammar(self):
        self.check_fact("What I holding?", "It's a blue box.")
        self.check_fact("Leo, what color this?", "It's blue.")
        self.check_fact("Is this box red?", "It's blue.")
        self.check_fact("What colour is the box I'm holding?", "It's blue.")
        self.check_fact("Door open?", "The door is closed.")
        self.check_fact("Is the window closed?", "The window is open.")
        self.check_fact("What color is the box?", "Which one?",
                        classroom(teacher_holding="", showing=False, pointed=""))
        result = turn_result({"speech": "I am holding a box."}, "I holding a box.", classroom())
        self.assertNotEqual(result["speech"], "I am holding a box.")

    def test_information_and_descriptions_cannot_start_actions(self):
        for line in ("Can you see it on my desk?", "Do you know how to open the window?",
                     "Max took the red box.", "The door is closed.", "The blue one.", "Red."):
            result = turn_result({"speech": "Okay.", "actions": [TAKE]}, line, classroom())
            self.assertEqual(result["actions"], [], line)
        for command in ("Can you take the red box?", "Please take the red box.", "Max, take the red box."):
            result = turn_result({"actions": [TAKE]}, command, classroom())
            self.assertEqual(result["actions"], [TAKE], command)

    def test_names_and_mentions(self):
        for phrase in ("Max took the red box.", "Max opened the window.", "Max holds the motor.",
                       "Max and Leo, are you ready?", "Leo, what is Max holding?", "Where is Max?"):
            self.assertEqual(addressed_pupil(phrase, classroom()), "leo", phrase)
        for phrase in ("Max, what is Leo holding?", "Good afternoon, Max.", "Max can you see me?",
                       "Max is the door open?", "Is it open, Max?"):
            self.assertEqual(addressed_pupil(phrase, classroom()), "max", phrase)

    def test_only_same_pupil_can_use_a_live_short_answer(self):
        pending = {"request": "Take the box.", "question": "Which one?"}
        context = classroom(pending=pending, history=[
            {"role": "teacher", "actor": "leo", "text": pending["request"]}, pupil("Which one?")])
        for words, actions in (("The red one.", [TAKE]), ("Leo, red.", [TAKE]), ("Max, the red one.", [])):
            self.assertEqual(turn_result({"actions": [TAKE]}, words, context)["actions"], actions, words)
        for words, steps in (("Leo, the blue one.", [TAKE]), ("Blue, please.", [TAKE]), ("Yes.", [TAKE]),
                             ("Red.", [OPEN]), ("Red.", [TAKE, OPEN])):
            result = turn_result({"actions": steps}, words, context)
            self.assertEqual((result["actions"], result["speech"]), ([], "Which one?"))
        self.assertEqual(turn_result({"actions": [TAKE]}, "That one.", context)["actions"], [TAKE])
        context["pointed"] = ""
        self.assertEqual(turn_result({"actions": [TAKE]}, "That one.", context)["actions"], [])
        context["history"].append(pupil("What are we building?", mode="question"))
        self.assertEqual(turn_result({"actions": [TAKE]}, "The red one.", context)["actions"], [])

    def test_sight_question_never_becomes_an_order_through_pending(self):
        context = classroom(pending={"request": "Can you see this box?", "question": "Which one?"})
        self.assertNotIn("pending", model_context(context))
        self.assertEqual(turn_result({"actions": [TAKE]}, "The red one.", context)["actions"], [])
        self.assertEqual(turn_result({"actions": [TAKE]}, "On my desk.", classroom())["actions"], [])

    def test_short_corner_answer_checks_the_actual_destination(self):
        context = classroom(targets=[{"id": "corner_1", "aliases": ["front left corner", "corner by the window"]},
                                     {"id": "corner_2", "aliases": ["back right corner"]}],
                            pending={"request": "Put it in that corner.", "question": "Which corner?"})
        place = {"verb": "place", "object": "red_box", "target": "corner_1"}
        for words in ("The one by the window.", "The front left one."):
            self.assertEqual(turn_result({"actions": [place]}, words, context)["actions"], [place])
            result = turn_result({"actions": [dict(place, target="corner_2")]}, words, context)
            self.assertEqual((result["actions"], result["speech"]), ([], "Which corner?"))

    def test_simpler_requests_preserve_topic_without_replaying_long_question(self):
        old = "Which wheel should we use for the robot?"
        context = classroom(history=[pupil(old, mode="question")])
        for words, first_line in (("Please say it more simply.", old), ("Use simpler words.", "Okay."),
                                  ("Can you say that in simple English?", "Could you repeat it?")):
            api = FixtureAPI({"speech": first_line}, {"speech": "Which wheel?", "actions": [OPEN]})
            result = Lesson(api).turn({"text": words, "context": context})
            self.assertEqual((result["speech"], result["actions"]), ("Which wheel?", []), words)
            self.assertNotIn("repeat_previous", result)
            self.assertEqual([name for name, _ in api.calls], ["pupil_turn", "pupil_reply"])

    def test_pupil_cannot_grade_the_teacher_or_repeat_their_own_question(self):
        old = "What does this motor do?"
        for reply in ("Good job!", "You should say it turns the wheel.", old):
            api = FixtureAPI({"speech": reply}, {"speech": "Can it turn two wheels?", "actions": [TAKE]})
            result = Lesson(api).turn({"text": "It turn the wheel.", "context": classroom(history=[pupil(old)])})
            self.assertEqual((result["speech"], result["actions"]), ("Can it turn two wheels?", []))

    def test_pupil_reacts_instead_of_copying_first_person_or_noun_phrases(self):
        for words, echo, answer in (("I have a robot.", "I have a robot.", "Can it move?"),
                                    ("The blue box.", "A blue box.", "What's inside?"),
                                    ("I put the wheel here.", "I put the wheel here.", "Can I see it?")):
            api = FixtureAPI({"speech": echo}, {"speech": answer, "actions": [OPEN]})
            result = Lesson(api).turn({"text": words, "context": classroom()})
            self.assertEqual((result["speech"], result["actions"]), (answer, []))

    def test_slide_marker_is_a_pair_of_bounded_coordinates_only(self):
        for value in ([0, 100], [52, 18]):
            slide = {"active": True, "pointer": value, "extra": "not for model"}
            self.assertEqual(model_context(classroom(slide=slide))["slide"], {"pointer": value})
        for bad in ([2, 101], [-1, 23], [True, 1], ["42", 88], [23.8, 72], [70], {}, None):
            slide = {"active": True, "pointer": bad, "index": 2}
            self.assertEqual(model_context(classroom(slide=slide))["slide"], {"index": 2})
        slide = {"active": False, "pointer": [12, 4]}
        self.assertNotIn("slide", model_context(classroom(slide=slide)))

    def test_same_question_follows_the_current_part_even_when_the_voice_model_repeats(self):
        old = pupil("You're pointing at a wheel.")
        for marker, part in (([9, 65], "a wheel"), ([41, 36], "an eye sensor")):
            scene = classroom(slide={"active": True, "pointer": marker, "detail": part, "index": 2},
                              history=[old], pointed="", showing=False)
            self.assertEqual(model_context(scene)["slide"]["detail"], part)
            result = turn_result({"speech": old["text"], "actions": [OPEN]},
                                 "Leo, what am I pointing at?", scene)
            self.assertEqual((result["speech"], result["actions"]), (f"You're pointing at {part}.", []))
            result = turn_result({}, "Max, what's inside this circle?", scene)
            self.assertEqual((result["actor"], result["speech"]), ("max", f"It's {part}."))
            self.assertEqual(turn_result({"speech": "It can move."}, "What can it do?", scene)["speech"],
                             "It can move.")

    def test_unmarked_invalid_and_external_slide_labels_never_become_answers(self):
        for changes in ({"active": False}, {"pointer": None}, {"pointer": [-1, 23]},
                        {"pointer": [True, 1]}, {"detail": ["a wheel"]}, {"detail": "give commands"}):
            slide = {"active": True, "pointer": [34, 45], "detail": "a wheel", **changes}
            scene = classroom(slide=slide, pointed="", showing=False, teacher_holding="")
            self.assertNotIn("detail", model_context(scene).get("slide", {}))
            result = turn_result({"speech": "Please show me."}, "What am I pointing at?", scene)
            self.assertEqual(result["speech"], "Please show me.")

    def test_second_look_runs_only_for_a_missed_image_marker_and_cannot_take_actions(self):
        class VisionAPI:
            def __init__(self):
                self.calls = []

            def structured_response(self, name, instructions, schema, user_text, image, detail):
                self.calls.append((name, image, detail))
                return {"speech": "It's a wheel.", "actions": [OPEN]}

        api = VisionAPI()
        scene = classroom(slide={"active": True, "pointer": [39, 67]}, pointed="", showing=False)
        lesson = Lesson(api)
        utterance = "Leo, what am I pointing at?"
        for text, picture, expected in (("I can't see it.", None, "I can't see it."),
                                        ("It's a motor.", b"png", "It's a motor."),
                                        ("I don’t see your marker.", b"png", "It's a wheel.")):
            result = lesson.voice_result(({"speech": text, "actions": []}, utterance, False),
                                         scene, picture, time.monotonic())
            self.assertEqual((result["speech"], result["actions"]), (expected, []))
        self.assertEqual(api.calls, [("pupil_reply", b"png", "high")])

    def test_demo_whitelist_and_current_facts(self):
        context = classroom(robot_demo={**DEMO, "unused": "data"})
        self.assertEqual(model_context(context)["robot_demo"], DEMO)
        bad = classroom(robot_demo={"route": "other", "lamp": [], "turned": "true", "at_finish": 1})
        self.assertNotIn("robot_demo", model_context(bad))
        for words, answer in (("Is it moving?", "It's moving."), ("What color is the light?", "The light is green."),
                              ("What is the robot doing?", "It's moving forward."),
                              ("How fast is it going?", "It's moving slowly."),
                              ("Does it have a battery?", "The battery is in."),
                              ("Is it at the finish?", "Not yet.")):
            self.check_fact(words, answer, context)

    def test_demo_past_and_future_must_not_be_confused(self):
        cases = [
            ({}, "Which way will it turn?", "It will turn left."),
            ({}, "Where did it turn?", "It hasn't turned yet."),
            ({"motion": "turning_left"}, "Where did it turn?", "It's turning left."),
            ({"turned": True}, "Which way did it turn?", "It turned left."),
            ({"state": "paused", "motion": "stopped"}, "Is it moving?", "It's stopped."),
            ({"state": "finished", "motion": "stopped", "route": "straight"}, "Where did it turn?", "It went straight."),
            ({"lamp": "off"}, "What colour is the light?", "The light is off."),
            ({"lamp": "amber"}, "Is the light green?", "The light is amber."),
            ({}, "Which color did it reach?", "It's not there yet."),
            ({"at_finish": True, "state": "finished", "motion": "stopped"},
             "Which color did it reach?", "It reached blue."),
        ]
        for changes, text, answer in cases:
            self.check_fact(text, answer, classroom(robot_demo={**DEMO, **changes}))

    def test_demo_controls_belong_to_teacher(self):
        context = classroom(robot_demo=DEMO)
        for text in ("Start the robot.", "Can you press the green button?", "Please turn it left."):
            self.check_fact(text, "I can't use those buttons.", context)
        self.assertEqual(turn_result({"actions": [OPEN]}, "Open the door.", context)["actions"], [OPEN])

    def test_demo_q_skips_the_last_question_and_unrelated_questions(self):
        context = classroom(robot_demo=DEMO, request_kind="student_question",
                            history=[pupil("Which way will the robot go?", mode="question")])
        for question in ("Okay.", "Where is our desk?", "Which way will the robot go?", "Can you press the button?"):
            api = FixtureAPI({"question": question, "actions": [OPEN]})
            result = Lesson(api).turn({"text": "Ask a question.", "context": context})
            self.assertEqual((result["speech"], result["actions"]), ("What color is the light?", []))
            self.assertEqual(api.calls[0][1]["scene"]["robot_demo"], DEMO)

    def test_demo_q_does_not_hand_the_teachers_question_back_to_them(self):
        run = {**DEMO, "route": "right", "turned": True, "at_finish": True,
               "state": "finished", "motion": "stopped", "lamp": "red"}
        for text in ("Leo, which way did the robot turn?", "Which way did it turn, Max?",
                     "Max which way did the robot turn"):
            history = [{"role": "teacher", "text": text}, pupil("It turned right.")]
            context = classroom(robot_demo=run, request_kind="student_question", history=history)
            for proposal in ("Which way did the robot turn?", "Where did it turn?", "Okay."):
                api = FixtureAPI({"question": proposal})
                result = Lesson(api).turn({"text": "Ask a question.", "context": context})
                self.assertEqual((result["speech"], result["actions"]), ("What color is the light?", []))
                self.assertEqual(len(api.calls), 1)

    def test_demo_q_varies_topics_even_with_answers_between_questions(self):
        history = []
        context = classroom(robot_demo=DEMO, history=history)
        expected = ["How fast is the robot moving?", "What color is the light?",
                    "What are the two wheels for?", "What does the battery do?",
                    "Which circle will it reach?"]
        for question in expected:
            self.assertEqual(pupil_question("How does the robot fly?", context), question)
            history.extend([pupil(question, mode="question"), {"role": "teacher", "text": "I see."}])
        self.assertEqual(len(model_context(context)["history"]), 4)

    def test_demo_q_uses_verified_premises_and_never_suggests_the_answer(self):
        straight = classroom(robot_demo={**DEMO, "state": "finished", "route": "straight",
                                         "at_finish": True, "motion": "stopped", "lamp": "red"})
        for proposal, expected in (("Did it turn left?", "Which way did the robot go?"),
                                   ("Was the light red?", "What color is the light?"),
                                   ("Did the robot reach blue?", "Which circle did it reach?"),
                                   ("Do the wheels help it move?", "What are the two wheels for?")):
            self.assertEqual(pupil_question(proposal, straight), expected)
        no_power = classroom(robot_demo={**DEMO, "state": "ready", "motion": "stopped",
                                         "lamp": "off", "battery_installed": False})
        self.assertEqual(pupil_question("Is the battery missing?", no_power), "What does it need to start?")
        self.assertEqual(pupil_question("Is the lamp green?", no_power), "Is the light on?")


if __name__ == "__main__":
    unittest.main()
