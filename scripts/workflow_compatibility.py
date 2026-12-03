"""Envelope5步骤metadata的有界读取合同，不恢复执行或正文。"""
import uuid


def _uuid(value):
    if not isinstance(value, str) or len(value) != 36:
        return None
    try:
        result = str(uuid.UUID(value))
        return result if result == value.lower() else None
    except ValueError:
        return None


def _integer(value, lower, upper):
    return type(value) is int and lower <= value <= upper


def valid_workflow_record(value):
    keys = {"policyVersion", "definitionID", "definitionVersion", "stepIDs", "externalStepIndices", "facts"}
    if not isinstance(value, dict) or set(value) != keys or type(value["policyVersion"]) is not int or value["policyVersion"] != 1:
        return False
    if not _uuid(value["definitionID"]) or not _integer(value["definitionVersion"], 1, 9_223_372_036_854_775_807):
        return False
    steps, external, facts = (value[k] for k in ("stepIDs", "externalStepIndices", "facts"))
    if not isinstance(steps, list) or not 1 <= len(steps) <= 100:
        return False
    normalized = [_uuid(v) for v in steps]
    if None in normalized or len(set(normalized)) != len(steps):
        return False
    if not isinstance(external, list) or not all(_integer(v, 0, len(steps) - 1) for v in external) or sorted(set(external)) != external:
        return False
    if not isinstance(facts, list) or len(facts) > 2 * len(steps):
        return False
    required = {"sequence", "stepIndex", "stepID", "phase", "inputBytes", "outputBytes", "totalOutputBytes"}
    phases = {"running": {None}, "succeeded": {None}, "failed": {"inputLimit", "outputLimit", "hostFailed"},
              "cancelled": {"cancelled", "hostCancelled"}, "timedOut": {"wallTimeout"},
              "unknown": {"hostThrew", "hostUnknown", "cancelled", "wallTimeout"}}
    previous, children = None, set()
    for sequence, fact in enumerate(facts):
        if not isinstance(fact, dict) or not required <= set(fact) <= required | {"reason", "childInvocationID"}:
            return False
        index, phase, reason, child = (fact.get(k) for k in ("stepIndex", "phase", "reason", "childInvocationID"))
        if not _integer(fact["sequence"], sequence, sequence) or not _integer(index, 0, len(steps) - 1) or _uuid(fact["stepID"]) != normalized[index]:
            return False
        if not isinstance(phase, str) or phase not in phases or (reason is not None and not isinstance(reason, str)) or reason not in phases[phase]:
            return False
        if child is not None and not _uuid(child):
            return False
        child = _uuid(child) if child is not None else None
        if not all(_integer(fact[k], 0, 4_194_304) for k in ("inputBytes", "outputBytes", "totalOutputBytes")):
            return False
        if fact["inputBytes"] > 1_048_576 and not (phase == "failed" and reason == "inputLimit"):
            return False
        if previous is not None and previous["stepIndex"] == index:
            if previous["phase"] != "running" or phase == "running" or _uuid(previous.get("childInvocationID")) != child or previous["inputBytes"] != fact["inputBytes"] or fact["totalOutputBytes"] != previous["totalOutputBytes"] + fact["outputBytes"]:
                return False
        else:
            if index != (previous["stepIndex"] + 1 if previous else 0) or (previous and previous["phase"] != "succeeded"):
                return False
            if fact["outputBytes"] != 0 or fact["totalOutputBytes"] != (previous["totalOutputBytes"] if previous else 0):
                return False
            if phase != "running" and not (phase == "failed" and reason == "inputLimit" and child is None):
                return False
            if phase == "running":
                if (child is not None) != (index in external) or (child is not None and child in children):
                    return False
                if child is not None:
                    children.add(child)
        previous = fact
    return True
