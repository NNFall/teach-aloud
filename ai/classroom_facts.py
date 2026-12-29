"""Short pupil answers grounded in world.describe_items and session._finish_plan."""
import re


_BOXES = ("blue_box", "red_box")
_PUPILS = ("leo", "max")
_PLACES = {
    "teacher_desk": "on your desk",
    "floor": "on the floor",
    "corner_1": "in the front left corner",
    "corner_2": "in the back right corner",
    **{f"desk_{i}": f"on desk {word}" for i, word in enumerate(("one", "two", "three", "four", "five"), 1)},
}
_QUESTION = re.compile(
    r"(?P<ask>where(?: is|'s)|who has|who(?: is|'s) holding|"
    r"(?:where )?did (?P<by>you|leo|max) (?:put|place)|who (?:put|placed)) "
    r"(?P<ref>it|(?:the |this |that )?(?:(?P<color>blue|red) (?:parts )?)?(?:box|one))"
    r"(?: (?P<place>on my (?:desk|table)|on the teacher's desk|on the floor))?"
)


def _past_reply(match, event, actor, boxes, box):
    # A surface is not evidence that a pupil performed an action.
    if (not isinstance(event, dict) or event.get("type") != "action_result"
            or event.get("verb") != "place" or event.get("ok") is not True):
        return ""
    pupil, obj, target = event.get("actor"), event.get("object"), event.get("target")
    if pupil not in _PUPILS or obj not in _BOXES or obj not in boxes or (box and box != obj):
        return ""
    location = _PLACES.get(target) if isinstance(target, str) else None
    requested = actor if match["by"] == "you" else match["by"]
    if not location or (requested and pupil != requested):
        return ""
    if match["place"]:
        expected = "floor" if match["place"] == "on the floor" else "teacher_desk"
        if target != expected or match["ask"].startswith("where"):
            return ""
    subject = "I" if pupil == actor else pupil.capitalize()
    if match["ask"].startswith("where"):
        return f"{subject} put it {location}."
    if requested:
        return "Yes, I did." if pupil == actor else "Yes, he did."
    return f"{subject} did."


def placement_reply(phrase, context, actor):
    """Return no answer when either the reference or the requested fact is unknown."""
    if actor not in _PUPILS or not isinstance(phrase, str) or not isinstance(context, dict):
        return ""
    match = _QUESTION.fullmatch(" ".join(phrase.replace("’", "'").split()).rstrip("?.!"))
    items = context.get("items")
    if not match or not isinstance(items, list):
        return ""
    point = context.get("pointed")
    if isinstance(point, dict):
        point = point.get("id")
    boxes = {}
    for row in items:
        key = row.get("id") if isinstance(row, dict) else row
        if key in _BOXES:
            if key in boxes:
                return ""
            boxes[key] = row if isinstance(row, dict) else {}
        elif point and point == key and match["ref"] in ("it", "this one", "that one"):
            return ""
    box = point if point in _BOXES else ""
    if match["color"]:
        box = f"{match['color']}_box"
    ask = match["ask"]
    if match["by"] or ask in ("who put", "who placed"):
        return _past_reply(match, context.get("recent_event"), actor, boxes, box)

    # The current holder takes precedence: even a carried item has coordinates
    # and may briefly coincide with a surface. A past event is never a location.
    if not box and len(boxes) == 1 and (match["ref"].endswith("box") or len(items) == 1):
        box = next(iter(boxes))
    if not box or match["place"]:
        return ""
    item = boxes.get(box, {})
    holder = item.get("holder")
    if holder in _PUPILS:
        return "I have it." if holder == actor else f"{holder.capitalize()} has it."
    if holder == "teacher":
        return "You have it."
    if holder != "":
        return ""
    if ask.startswith("who"):
        return "No one is holding it."
    surface = item.get("surface")
    place = _PLACES.get(surface) if isinstance(surface, str) else None
    return f"It's {place}." if place else ""


def air_facts(context):
    """Only report an actual reading from the simulated window station."""
    raw = context.get("room_air")
    if not isinstance(raw, dict):
        return {}
    degrees, draft = raw.get("temperature_c"), raw.get("draft")
    if type(degrees) is not int or not 17 <= degrees <= 23 or type(draft) is not bool:
        return {}
    return {"temperature_c": degrees, "draft": draft}


def air_reply(phrase, context):
    air = air_facts(context)
    if not air:
        return ""
    degrees, draft = air["temperature_c"], air["draft"]
    if re.fullmatch(r"(?:what(?:'s| is) (?:the |our )?(?:room |classroom )?temperature|"
                    r"how (?:warm|cold) is it|how many degrees(?: is it)?)(?: in (?:here|the (?:class)?room)| now)?", phrase):
        return f"It's {degrees} degrees."
    if re.fullmatch(r"(?:is there a (?:draught|draft|breeze)|how(?:'s| is) the air|"
                    r"(?:can|do) you feel (?:a|the) (?:draft|draught|breeze|wind))(?: in here| now)?", phrase):
        return "I feel a breeze." if draft else "The air is still."
    if re.fullmatch(r"(?:are you|do you feel|is it|is the (?:class)?room) (?:a bit |too |still )?cold"
                    r"(?: in here| here| now| in the (?:class)?room)?", phrase):
        if degrees <= 19:
            return "Yes, I feel cold."
        return "No, I feel a breeze." if draft else "No, I'm fine."
    if re.fullmatch(r"why (?:is it|is the (?:class)?room|are you) (?:so )?cold(?: in here| here| today)?", phrase):
        if draft:
            return "The window is open."
        if degrees < 21:
            return "It's still warming up."
        return "I'm not sure."
    return ""
