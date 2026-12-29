"""Verify peer handoffs against the current classroom snapshot and an explicit request."""
import re


PUPILS = ("leo", "max")
_BOXES = ("blue_box", "red_box")
_RECIPIENT = re.compile(r"(?:to )?(leo|max|me)(?:,? please)?")
_WHO = re.compile(r"who(?: should i (?:give|pass|hand) (?:it|the box) to)?\?")
_ORDER = re.compile(
    r"(?:(?:please|now|can you|will you|could you|would you)[, ]+)*"
    r"(?:(?:pick up|take|get|grab) (?P<pick>.+?),? (?:and |then |and then ))?"
    r"(?P<verb>give|pass|hand|bring|take|carry|deliver) (?:over )?(?P<back>back )?"
    r"(?:(?P<first>leo|max|me|him) )?(?P<item>.+?)(?P<return> back)?"
    r"(?: (?:over )?to (?P<last>leo|max|me|him))?(?:,? please)?"
)
_HOLDER = re.compile(
    r"(?:who(?: has got| has|'s got| is holding|'s holding| holds)|"
    r"does (?:leo|max) have|do you have|(?:has (?:leo|max)|have you) got|(?:is (?:leo|max)|are you) holding) "
    r"(?:now )?(?P<item>.+?)(?: (?:now|right now|at the moment))?"
)
_PAST = re.compile(
    r"who (?:(?:gave|passed|handed) (?:(?P<to>you|leo|max) (?P<what>.+)|(?P<item>.+) to (?P<recipient>you|leo|max))"
    r"|did (?P<by>you|leo|max) (?:give|pass|hand) (?P<ref>.+) to)"
)


def recipient_answer(text, pending):
    """A name after 'Who should I give it to?' is a recipient, not a vocative."""
    answer = _RECIPIENT.fullmatch(text.rstrip(".?! "))
    return answer[1] if answer and _WHO.fullmatch(pending.get("question", "").lower()) else ""


def confirmed_handoff(context, items):
    """A successful exchange identifies 'it' only while the recipient still has it."""
    event = context.get("recent_event")
    if not isinstance(event, dict) or event.get("type") != "action_result" or event.get("ok") is not True:
        return {}
    source, target, obj = event.get("actor"), event.get("target"), event.get("object")
    if (event.get("verb") != "give" or source not in PUPILS or target not in PUPILS or source == target
            or not isinstance(context.get("items"), list) or len(context["items"]) != len(items)
            or not isinstance(obj, str) or not isinstance(items.get(obj), dict) or items[obj].get("holder") != target):
        return {}
    return {"type": "action_result", "actor": source, "verb": "give", "object": obj, "target": target, "ok": True}


def _order(phrase):
    match = _ORDER.fullmatch(phrase)
    if not match:
        return None
    recipient = match["first"] or match["last"] or ""
    back = bool(match["return"] or match["back"])
    item = match["item"]
    if (recipient == "me" or not recipient and not back and match["verb"] not in ("give", "pass", "hand")):
        return None
    if match["pick"] and item == "it":
        item = match["pick"]
    elif match["pick"] or match["first"] and match["last"]:
        item = ""
    return item, recipient, back


def _request(phrase, pending):
    if order := _order(phrase):
        return order
    if not pending or not (prior := _order(pending["request"])):
        return None
    reference, target, back = prior
    if answer := recipient_answer(phrase, pending):
        return reference, answer, back
    if (re.match(r"which (?:box|one|item)\b", pending["question"].lower())
            and re.fullmatch(r"(?:(?:the )?(?:blue|red)(?: (?:one|box))?|(?:this|that)(?: one| box)?)(?:,? please)?", phrase)):
        return re.sub(r",? please$", "", phrase), target, back
    return None


def _resolve(reference, items, names, pointed, held, event):
    ref = re.sub(r"^(?:the|a|an|this|that|your) ", "", reference)
    if color := re.fullmatch(r"(blue|red)(?: (?:parts )?(?:one|box))?", ref):
        return color[1] + "_box"
    if ref in ("box", "parts box", "it", "this", "that", "one"):
        boxes = set(_BOXES) & items.keys()
        eligible = boxes if ref.endswith("box") else items.keys()
        # "Pass it back" refers to the object in the pupil's hands.
        if ref == "it":
            if held in eligible:
                return held
            if event.get("object") in eligible:
                return event["object"]
        if pointed in eligible:
            return pointed
        if reference.startswith(("this", "that")):
            return ""
        if held in eligible:
            return held
        if event.get("object") in eligible:
            return event["object"]
        return next(iter(eligible)) if len(eligible) == 1 else ""
    matches = names.get(ref, set()) & items.keys()
    return next(iter(matches)) if len(matches) == 1 else ""


def _owner_reply(holder, actor):
    if holder in PUPILS:
        return "I have it." if holder == actor else f"{holder.capitalize()} has it."
    if holder == "teacher":
        return "You have it."
    return "No one is holding it." if holder == "" else "I'm not sure."


def handoff_check(phrase, context, actor, pending, items, students, names, pointed):
    """Return a grounded line, the only acceptable plan, or None outside the exercise."""
    order = _request(phrase, pending)
    enabled = context.get("pupil_handoff") is True
    if not enabled:
        return "I can only give it to you." if order and order[1] in PUPILS else None
    match = _HOLDER.fullmatch(phrase)
    past = _PAST.fullmatch(phrase)
    if not order and not match and not past:
        return None
    # Collapsing duplicate IDs could hide a second, incompatible holder.
    if not isinstance(context.get("items"), list) or len(items) != len(context["items"]):
        return "I'm not sure."
    event = confirmed_handoff(context, items)
    if past:
        person = past["by"] or past["to"] or past["recipient"]
        person = actor if person == "you" else person
        reference = past["what"] or past["item"] or past["ref"]
        item = _resolve(reference, items, names, pointed, "", event)
        if not event or event["object"] != item or event["actor" if past["by"] else "target"] != person:
            return "I'm not sure."
        if past["by"]:
            return "Me." if event["target"] == actor else event["target"].capitalize() + "."
        return "I did." if event["actor"] == actor else event["actor"].capitalize() + " did."
    if match:
        item = _resolve(match["item"], items, names, pointed, "", event)
        if not item:
            return "Which one?" if match["item"] in ("the box", "it", "that box", "this box") else None
        record = items.get(item)
        return _owner_reply(record.get("holder"), actor) if isinstance(record, dict) else "I'm not sure."
    reference, target, back = order
    if not target and back and event.get("target") == actor:
        target = event["actor"]
    if target == "me":
        target = "teacher"
    if target not in (*PUPILS, "teacher") or target == actor:
        return "Who should I give it to?"
    actor_state, target_state = students.get(actor), students.get(target)
    if (not isinstance(actor_state, dict) or target in PUPILS and not isinstance(target_state, dict)
            or len(students) != len(context["students"])):
        return "I can't find them."
    if actor_state.get("busy"):
        return "I'm busy right now."
    if target in PUPILS and target_state.get("busy"):
        return f"{target.capitalize()} is busy."
    held = actor_state.get("holding", "")
    if not isinstance(held, str):
        return "I'm not sure."
    own_items = [key for key, row in items.items() if isinstance(row, dict) and row.get("holder") == actor]
    if len(own_items) > 1:
        return "My hands are full."
    if own_items:
        if held and held != own_items[0]:
            return "I'm not sure."
        held = own_items[0]
    item = _resolve(reference, items, names, pointed, held, event)
    if not item:
        return "Which one?"
    if not isinstance(items.get(item), dict):
        return "I can't find it."
    owner = items[item].get("holder")
    if owner not in ("", actor):
        return _owner_reply(owner, actor)
    if not order[1] and back and (event.get("object") != item or owner != actor):
        return "Who should I give it to?"
    if held and held != item:
        return "My hands are full."
    if held and owner != actor:
        return "I'm not sure."
    their_item = context.get("teacher_holding") if target == "teacher" else target_state.get("holding")
    if their_item or any(isinstance(row, dict) and row.get("holder") == target for row in items.values()):
        return "Your hands are full." if target == "teacher" else f"{target.capitalize()}'s hands are full."
    take = [] if owner == actor else [{"verb": "take", "object": item, "target": ""}]
    return take + [{"verb": "give", "object": item, "target": target}]
