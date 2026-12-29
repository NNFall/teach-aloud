"""Ground the tablet exercise in its own snapshot, separate from the test track."""
import re


PARTS = ("left_wheel", "right_wheel", "sensor", "battery")
WHEELS = PARTS[:2]
VERBS = ("attach", "remove")


def assembly_facts(context):
    """Only a complete, unambiguous assembly snapshot enables the tablet."""
    state = context.get("robot_assembly")
    if not isinstance(state, dict) or context.get("robot_demo"):
        return {}
    installed, pointed, busy = state.get("installed"), state.get("pointed", ""), state.get("busy")
    if (not isinstance(installed, list) or not all(part in PARTS for part in installed)
            or len(set(installed)) != len(installed) or pointed not in (*PARTS, "") or type(busy) is not bool):
        return {}
    return {"installed": [part for part in PARTS if part in installed], "pointed": pointed, "busy": busy}


def assembly_question(facts, recent):
    """Avoid premises from the physical prop, the running demo or an older build."""
    installed = facts["installed"]
    options = [
        "What is this part called?" if facts["pointed"] else "What are we building?",
        "What should we add next?" if len(installed) < len(PARTS) else "Is the robot ready?",
        "How many wheels are on the robot?",
        "What does the sensor do?",
        "Why do we need a battery?",
    ]
    return next(line for line in options if line[:-1].lower() not in recent)


_PART = (r"(?:(?:the|a|an|this|that|our|its) )?"
         r"(?:(?:left|right)(?:[- ]hand)?[- ](?:wheel|one)|wheel(?: on the (?:left|right))?|"
         r"(?:eye )?sensor|battery|part|one)|it|this|that")
_ORDER = re.compile(
    r"(?:(?:please|now|can you|could you|would you|will you)[, ]+)*"
    r"(?P<verb>attach|install|add|fit|insert|mount|connect|put on|put in|remove|detach|take off|disconnect|put|take) "
    rf"(?P<part>{_PART})(?: (?P<direction>to|on|onto|in|into|from|off)"
    r"(?: (?P<robot>(?:the|our|this|that) robot|it))?)?(?:,? please)?"
)
_WHEEL_ANSWER = re.compile(r"(?:the )?(left|right)(?:[- ]hand)?(?:[- ](?:one|wheel))?(?:,? please)?")
_STATE = r"(?:attached|installed|connected|in place|on|in|on the robot|missing|off|removed|detached)"


def _part(reference, pointed):
    for side in ("left", "right"):
        if side in reference:
            return f"{side}_wheel"
    for part in ("sensor", "battery"):
        if part in reference:
            return part
    return "" if "wheel" in reference and pointed not in WHEELS else pointed


def _order(phrase):
    match = _ORDER.fullmatch(phrase)
    if not match:
        return None
    verb, direction = match["verb"], match["direction"]
    remove = verb in ("remove", "detach", "take off", "disconnect", "take")
    if ((verb == "take" and direction != "off") or (verb == "put" and direction not in ("on", "in", "onto", "into"))
            or direction in ("to", "onto", "into", "from") and not match["robot"]
            or direction and (direction in ("off", "from")) != remove):
        return None
    return ("remove" if remove else "attach"), match["part"]


def _name(part):
    return part.replace("_", " ")


def _list_reply(installed, missing):
    parts = [part for part in PARTS if (part in installed) != missing]
    if not parts:
        return "Nothing is missing." if missing else "Nothing is attached yet."
    state = "missing" if missing else "attached"
    if len(parts) == len(PARTS):
        return f"All four parts are {state}."
    if len(parts) == 1:
        return f"The {_name(parts[0])} is {state}."
    names = ["the " + _name(part) for part in parts]
    if tuple(parts[:2]) == WHEELS:
        names[:2] = ["both wheels"]
    subject = ", ".join(names[:-1]) + " and " + names[-1] if len(names) > 1 else names[0]
    return f"{subject.capitalize()} are {state}."


def _fact(phrase, facts):
    installed, pointed = facts["installed"], facts["pointed"]
    phrase = re.sub(r" (?:now|so far|already|at the moment|right now)$", "", phrase)
    if re.fullmatch(r"(?:(?:what|which)(?: part| wheel)? (?:is|am) (?:this|that|it|i (?:pointing (?:at|to)|showing(?: you)?))"
                    r"|what(?:'s| is) (?:this|that|it)(?: (?:part|wheel))?(?: called)?"
                    r"|(?:which|what) (?:part|wheel) (?:am i showing|did i select|is selected))", phrase):
        part = _part(phrase, pointed)
        if not part:
            return "Which wheel?" if "wheel" in phrase else "Which part?"
        return f"It's the {_name(part)}."
    if re.fullmatch(r"(?:(?:what|which)(?: parts?| else)?(?:'s| is| are) (?:still )?(?:missing|left|needed|not attached)"
                    r"(?: (?:from|on) (?:our|the) robot)?|what(?:'s| is) (?:our|the) robot (?:still )?missing"
                    r"|(?:which parts?|what(?: (?:other )?parts?)?)(?: else)? (?:do (?:we|i)|does (?:the robot|it)) (?:still )?need"
                    r"(?: next| to (?:add|attach|install|start(?: it)?))?|what(?:'s| is) left to (?:add|attach|install))", phrase):
        return _list_reply(installed, True)
    if re.fullmatch(r"(?:(?:what|which)(?: parts?)?(?:'s| is| are) (?:already )?"
                    r"(?:attached|installed|connected|in place|on (?:it|(?:our|the) robot))(?: (?:to|on) (?:our|the) robot)?"
                    r"|(?:what|which)(?: parts?)? (?:have we|did we) (?:already )?(?:attach(?:ed)?|install(?:ed)?|add(?:ed)?))", phrase):
        return _list_reply(installed, False)
    if re.fullmatch(r"(?:is (?:it|(?:the|our) robot) (?:ready(?: to (?:start|run|go|move|drive))?|complete|finished)"
                    r"|can (?:we|i) (?:start|run|test|drive) (?:it|(?:the|our) robot)"
                    r"|are (?:we (?:done|ready)|all (?:the )?parts (?:attached|installed))"
                    r"|(?:is (?:anything|something)|are (?:any )?parts) (?:still )?missing)", phrase):
        if facts["busy"]:
            return "Please wait a moment."
        if len(installed) < len(PARTS):
            return _list_reply(installed, True)
        if "ready" in phrase or phrase.startswith("can "):
            return "Yes, it's ready."
        return "All four parts are attached."
    if re.fullmatch(r"(?:(?:can you|could you|please)[, ]+)*(?:start|run|drive|reset|stop) "
                    r"(?:it|(?:the|our|this) robot)(?:,? please)?", phrase):
        return "Only you can use those controls."
    if match := re.fullmatch(r"how many (wheels|parts)(?: (?:are (?:still )?(missing|attached|installed|on (?:the|our) robot)"
                             r"|(?:does (?:the robot|it)|do we) have))?", phrase):
        pool = WHEELS if match[1] == "wheels" else PARTS
        missing = match[2] == "missing"
        count = sum((part in installed) != missing for part in pool)
        number = ("No", "One", "Two", "Three", "Four")[count]
        noun = match[1].rstrip("s") if count == 1 else match[1]
        return f"{number} {noun} {'is' if count == 1 else 'are'} {'missing' if missing else 'attached'}."
    if match := re.fullmatch(r"(?:(?:which (?:wheel|side) (?:is )?|are (?:both |the )?wheels )"
                             r"(?:still )?(attached|installed|missing|on|on the robot)"
                             r"|(?:do we|does (?:it|the robot)) have both wheels"
                             r"|which wheel do we (?:still )?need(?: to (?:install|attach|add))?)", phrase):
        missing = match[1] == "missing" or "need" in phrase
        choices = [part for part in WHEELS if (part in installed) != missing]
        subject = ("Both wheels are" if len(choices) == 2 else "Neither wheel is" if not choices
                   else f"The {_name(choices[0])} is")
        return subject + (" missing." if missing else " attached.")
    if match := re.fullmatch(rf"(?:is (?:there )?|does (?:the robot|it) have |do we have |have we (?:installed|attached) )"
                             rf"({_PART})(?: (?:already |still )?{_STATE})?", phrase):
        reference = match[1]
        part = _part(reference, pointed)
        if not part:
            return "Which wheel?" if "wheel" in reference else "Which part?"
        return f"The {_name(part)} is {'attached' if part in installed else 'missing'}."
    return None


def _past_reply(phrase, context, facts):
    match = re.fullmatch(r"(?:what|which part) did (you|leo|max) (?:just )?(attach|install|add|remove|detach)", phrase)
    if not match:
        return None
    event = context.get("recent_event")
    verb = "remove" if match[2] in ("remove", "detach") else "attach"
    if (not isinstance(event, dict) or event.get("type") != "action_result" or event.get("ok") is not True
            or event.get("verb") != verb or event.get("actor") not in ("leo", "max")
            or event.get("object") not in PARTS or event.get("target", "") != ""
            or (event["object"] in facts["installed"]) != (verb == "attach")):
        return "I'm not sure."
    listener = context.get("active_student")
    requested = listener if match[1] == "you" else match[1]
    if requested != event["actor"]:
        return "I'm not sure."
    who = "I" if event["actor"] == listener else event["actor"].capitalize()
    return f"{who} {'attached' if verb == 'attach' else 'removed'} the {_name(event['object'])}."


def assembly_check(phrase, context, pending):
    """Return a grounded line, the sole permitted plan, or None for ordinary dialogue."""
    order = _order(phrase)
    facts = assembly_facts(context)
    if not facts:
        if order and re.search(r"\b(?:wheel|sensor|battery)\b", order[1]):
            return "I need the assembly screen."
        return None
    if reply := _past_reply(phrase, context, facts) or _fact(phrase, facts):
        return reply
    if not order and pending.get("question", "").lower() in ("which wheel?", "which part?", "which one?"):
        prior = _order(pending["request"])
        if prior and (prior[1] in ("it", "this", "that") or not _part(prior[1], "")):
            if answer := _WHEEL_ANSWER.fullmatch(phrase):
                order = (prior[0], answer[1] + " wheel")
            elif re.fullmatch(_PART, phrase):
                order = (prior[0], phrase)
            if order and "wheel" in prior[1] and _part(order[1], facts["pointed"]) not in WHEELS:
                return "Which wheel?"
    if not order:
        # A compound instruction never authorizes only the first step.
        if re.match(r"^(?:(?:can you|could you|would you|will you|please|now)[, ]+)*"
                    r"(?:attach|install|remove|detach|mount|insert|connect|disconnect|add|fit|take off|put on)\b", phrase):
            if re.search(r"\b(?:and|then|both|wheels)\b", phrase):
                return "Please ask for one part at a time."
            return "I can't change that part."
        return None
    verb, reference = order
    part = _part(reference, facts["pointed"])
    if not part:
        return "Which wheel?" if "wheel" in reference else "Which part?"
    if facts["busy"]:
        return "Please wait a moment."
    if (part in facts["installed"]) == (verb == "attach"):
        return f"The {_name(part)} is already {'attached' if verb == 'attach' else 'off'}."
    return [{"verb": verb, "object": part, "target": ""}]
