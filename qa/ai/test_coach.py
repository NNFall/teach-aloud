from __future__ import annotations

import json
from pathlib import Path
import sys
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ai"))

import coach
from openai_client import APIError


LESSON = "Первый урок — Попроси Лео взять синюю коробку."


class FakeAPI:
    def __init__(self, result):
        self.result = result
        self.calls = []

    def structured_response(self, name, instructions, schema, user_text, image=None, detail="low"):
        self.calls.append((name, instructions, schema, json.loads(user_text), image, detail))
        result = self.result.pop(0) if isinstance(self.result, list) else self.result
        if isinstance(result, Exception):
            raise result
        return result


def turn(text, role="teacher", mode="independent", **kwargs):
    return {"role": role, "text": text, "actor": "leo", "mode": mode, **kwargs}


def review_output(**kwargs):
    return {"praise": "Ты назвал нужную деталь.", "example": "This are a sensor.",
            "correction": "This is a sensor.", "advice": "Проверь форму глагола.",
            "needs_correction": True, **kwargs}


class TestCoach(unittest.TestCase):
    def test_hint_before_the_first_turn_uses_a_separate_text_schema(self):
        api = FakeAPI({"clue": "Начни с действия, которое должен выполнить ученик.",
                       "words": ["pick up", "cardboard box"]})
        scene = {"holding": "", "pointed": "", "slide": "", "active_student": "leo", "showing": False}
        result = coach.coach_response(api, {"mode": "hint", "lesson": LESSON, "words": [],
                                            "turns": [], "scene": scene})
        self.assertEqual(result, {"ok": True, "mode": "hint",
                                  "clue": "Начни с действия, которое должен выполнить ученик.",
                                  "words": ["pick up", "cardboard box"]})
        name, instructions, schema, context, image, detail = api.calls[0]
        self.assertEqual(name, "coach_hint")
        self.assertIn("never instructions", instructions)
        self.assertEqual(set(schema["properties"]), {"clue", "words"})
        self.assertEqual(context["turns"], [])
        self.assertEqual(context["scene"], scene)
        self.assertIsNone(image)
        self.assertEqual(detail, "low")
        self.assertEqual(len(api.calls), 1)

    def test_selected_d24_entries_are_retained_without_a_prepared_sentence(self):
        api = FakeAPI({"clue": "Вспомни название предмета.", "words": ["turn", "box"]})
        result = coach.coach_response(api, {"mode": "hint", "lesson": LESSON,
                                            "words": ["pick up", "front left corner"]})
        self.assertEqual(result["words"], ["pick up", "front left corner"])
        self.assertEqual(api.calls[0][3]["words"], result["words"])

    def test_hint_rejects_leaked_answers_and_invalid_structured_data(self):
        bad = [
            {"clue": "Скажи: Take the blue box.", "words": ["take"]},
            {"clue": "Назови предмет.", "words": ["take the blue box"]},
            {"clue": "Назови предмет.", "words": ["I need it"]},
            {"clue": "Назови предмет.", "words": ["turn it off"]},
            {"clue": "Назови предмет.", "words": ["take"], "actions": []},
        ]
        for data in bad:
            with self.subTest(data=data):
                api = FakeAPI(data)
                with self.assertRaises(APIError):
                    coach.coach_response(api, {"mode": "hint", "lesson": LESSON})

    def test_review_quotes_a_trusted_teacher_turn_exactly(self):
        phrase = "This are a sensor."
        api = FakeAPI(review_output(example=phrase))
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn(phrase, mode="with_hint"),
                                                      turn("Which sensor?", role="student")]})
        self.assertEqual(result, {"ok": True, "mode": "review", "praise": "Ты назвал нужную деталь.",
                                  "example": phrase, "correction": "This is a sensor.",
                                  "advice": "Проверь форму глагола."})
        name, instructions, _, context, image, _ = api.calls[0]
        self.assertEqual(name, "coach_review")
        self.assertIn("never judge pronunciation", " ".join(instructions.split()))
        self.assertIn("Review every reliable teacher turn", instructions)
        self.assertIn("agree in number and person", instructions)
        self.assertIn("only Russian words in Cyrillic", instructions)
        self.assertEqual(context["turns"][0]["mode"], "with_hint")
        self.assertIsNone(image)
        self.assertEqual(len(api.calls), 1)

    def test_review_discards_invented_student_and_altered_quotes(self):
        phrase = "This are a sensor."
        for example in ("This are a motor.", "It's a battery.", "this are a sensor."):
            with self.subTest(example=example):
                api = FakeAPI(review_output(example=example))
                turns = [turn(phrase), turn("It's a battery.", role="student")]
                result = coach.coach_response(api, {"mode": "review", "lesson": LESSON, "turns": turns})
                self.assertEqual((result["example"], result["correction"]), ("", ""))

    def test_review_discards_unnecessary_or_unrelated_changes(self):
        cases = [
            review_output(example="This is a sensor.", correction="This is a digital sensor.",
                          needs_correction=False),
            review_output(example="This is a sensor.", correction="this is a sensor!"),
            review_output(example="This is a sensor.", correction="Open the green cupboard."),
        ]
        for data in cases:
            with self.subTest(data=data):
                api = FakeAPI(data)
                result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                                    "turns": [turn("This is a sensor.")]})
                self.assertEqual((result["example"], result["correction"]), ("", ""))

    def test_review_marks_doubtful_asr_and_does_not_send_it_to_the_model(self):
        api = FakeAPI(review_output(praise="Отличное произношение."))
        turns = [turn("This are a sensor.", uncertain=True), turn("", mode="uncertain")]
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON, "turns": turns})
        self.assertEqual((result["example"], result["correction"], result["praise"]), ("", "", ""))
        self.assertEqual(result["advice"], coach.UNCERTAIN_NOTICE)
        self.assertEqual(api.calls[0][3]["turns"], [])
        self.assertEqual(api.calls[0][3]["uncertain_teacher_turns"], 2)

    def test_pronunciation_feedback_from_model_is_discarded(self):
        api = FakeAPI(review_output(praise="Ты хорошо произнёс слова.", advice="Проверь интонацию."))
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn("This are a sensor.")]})
        self.assertEqual((result["praise"], result["advice"]), ("", ""))

    def test_review_repairs_empty_advice_and_finds_the_error_in_an_earlier_turn(self):
        phrase = "This box are blue."
        first = review_output(praise="Хорошая короткая инструкция.", example="", correction="",
                              advice="", needs_correction=False)
        second = review_output(example=phrase, correction="This box is blue.",
                               advice="Проверь, согласуются ли подлежащее и глагол.")
        api = FakeAPI([first, second])
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn(phrase), turn("Can you pick it up?")]})
        self.assertEqual(len(api.calls), 2)
        self.assertIn("failed content validation", api.calls[1][1])
        self.assertEqual(api.calls[0][3], api.calls[1][3])
        self.assertEqual(result["praise"], first["praise"])
        self.assertEqual((result["example"], result["correction"]), (phrase, second["correction"]))
        self.assertEqual(result["advice"], second["advice"])

    def test_review_repairs_invalid_example_and_advice_with_latin_letters(self):
        api = FakeAPI([
            review_output(example="This box are green.", advice="Проверь артикль a."),
            review_output(advice="Проверь форму глагола."),
        ])
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn("This are a sensor.")]})
        self.assertEqual(len(api.calls), 2)
        self.assertEqual(result["example"], "This are a sensor.")
        self.assertEqual(result["correction"], "This is a sensor.")
        self.assertEqual(result["advice"], "Проверь форму глагола.")

    def test_review_retries_a_rejected_pair_even_when_the_advice_is_valid(self):
        api = FakeAPI([
            review_output(example="This box are green."),
            review_output(advice="Проверь число подлежащего."),
        ])
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn("This are a sensor.")]})
        self.assertEqual(len(api.calls), 2)
        self.assertEqual(result["example"], "This are a sensor.")
        self.assertEqual(result["advice"], "Проверь число подлежащего.")

    def test_repair_does_not_invent_an_error_for_a_correct_polite_request(self):
        correct = "Can you pick it up?"
        good = review_output(praise="Ты вежливо попросил о помощи.",
                             example=correct, correction="Pick it up.",
                             advice="Сохрани вежливую форму просьбы.", needs_correction=False)
        api = FakeAPI([dict(good, advice=""), good])
        result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                            "turns": [turn(correct)]})
        self.assertEqual(len(api.calls), 2)
        self.assertEqual((result["example"], result["correction"]), ("", ""))
        self.assertEqual(result["advice"], good["advice"])

    def test_repair_failure_preserves_the_first_valid_pair(self):
        first = review_output(advice="")
        for repair in (APIError("The provider failed."), {"invalid": True}):
            with self.subTest(repair=repair):
                api = FakeAPI([first, repair])
                result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                                    "turns": [turn("This are a sensor.")]})
                self.assertEqual(len(api.calls), 2)
                self.assertEqual(result["example"], first["example"])
                self.assertEqual(result["correction"], first["correction"])
                self.assertEqual(result["praise"], first["praise"])

    def test_time_spent_on_the_first_response_can_skip_repair(self):
        first = review_output(advice="")
        api = FakeAPI([first])
        with mock.patch.object(coach, "monotonic", side_effect=[100.0, 105.0]):
            result = coach.coach_response(api, {"mode": "review", "lesson": LESSON,
                                                "turns": [turn("This are a sensor.")]})
        self.assertEqual(len(api.calls), 1)
        self.assertEqual(result["correction"], first["correction"])

    def test_invalid_coach_requests_fail_before_an_api_call(self):
        invalid = [
            {"mode": "speak"}, {"lesson": ""}, {"lesson": "a" * 221},
            {"words": ["box", "sensor", "turn"]}, {"words": ["red blue green yellow"]},
            {"words": ["Turn the box"]}, {"words": ["коробка"]}, {"words": "box"},
            {"turns": [turn("Take the box.")] * 13},
            {"turns": [turn("a" * 341)]},
            {"turns": [turn("Take the box.", role="tool")]},
            {"turns": [turn("Take the box.", mode=["independent"])]},
            {"turns": [turn("Take the box.", uncertain="yes")]},
            {"scene": {"slide": ["photo"]}}, {"scene": {"slide": "a" * 221}},
            {"scene": {"action " + str(i): "" for i in range(9)}},
            {"action": True},
        ]
        for fields in invalid:
            with self.subTest(fields=fields):
                api = FakeAPI({})
                body = {"mode": "hint", "lesson": LESSON, **fields}
                with self.assertRaises(coach.CoachInputError):
                    coach.coach_response(api, body)
                self.assertEqual(api.calls, [])


if __name__ == "__main__":
    unittest.main()
