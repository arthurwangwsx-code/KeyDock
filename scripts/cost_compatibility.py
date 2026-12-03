"""安装前只读费用合同；金额保持字符串和精确十进制，不经浮点或当前费率重算。"""
import re
from decimal import Decimal


def computed_amount(text):
    if not isinstance(text, str) or not 1 <= len(text.encode("utf-8")) <= 384:
        return None
    match = re.fullmatch(r"([0-9]+)(?:\.([0-9]+))?(?:[eE]([+-]?[0-9]{1,3}))?", text, re.ASCII)
    if match is None: return None
    integer, fraction, power = match.groups(); fraction = fraction or ""
    exponent = int(power or "0")
    if not -256 <= exponent <= 256 or len(integer + fraction) > 256: return None
    raw_digits = integer + fraction
    mantissa = int(raw_digits)
    storage_exponent = exponent - len(fraction)
    # 字符串解析先保留输入scale；不把1e128改写成可表示的10e127后再放行。
    while mantissa > 2 ** 128 - 1:
        if mantissa % 10: return None
        mantissa //= 10; storage_exponent += 1
    if not -128 <= storage_exponent <= 127: return None
    digits = raw_digits.lstrip("0")
    if not digits: return Decimal(0)
    exponent -= len(fraction)
    while digits.endswith("0"):
        digits = digits[:-1]; exponent += 1
    if len(digits) > 38 or not -256 <= exponent <= 256: return None
    return Decimal(text)


def threshold_amount(text):
    if not isinstance(text, str) or len(text.encode("utf-8")) > 37: return None
    if re.fullmatch(r"(?:0|[1-9][0-9]{0,17})(?:\.[0-9]{1,18})?", text, re.ASCII) is None: return None
    canonical = text.rstrip("0").rstrip(".") if "." in text else text
    if len(canonical.replace(".", "").lstrip("0")) > 18: return None
    value = computed_amount(text)
    return value if value is not None and value > 0 else None


def valid_cost_limit(value):
    return (isinstance(value, dict) and set(value) == {"currency", "maximumAmount"} and
            isinstance(value["currency"], str) and re.fullmatch(r"[A-Z]{3}", value["currency"], re.ASCII) is not None and
            threshold_amount(value["maximumAmount"]) is not None)


def valid_cost_budget(value):
    if not isinstance(value, dict) or set(value) != {"policyVersion", "limit", "rateFingerprint", "knownAmount", "completedTurns", "status"}:
        return False
    if (type(value["policyVersion"]) is not int or value["policyVersion"] != 1 or not valid_cost_limit(value["limit"]) or
            not isinstance(value["rateFingerprint"], str) or re.fullmatch(r"[0-9a-f]{64}", value["rateFingerprint"], re.ASCII) is None or
            type(value["completedTurns"]) is not int or not 0 <= value["completedTurns"] <= 16):
        return False
    text = value["knownAmount"]; known = None if text is None else computed_amount(text)
    if text is not None and known is None: return False
    state = value["status"]
    if state == "usageUnavailable": return True
    if known is None: return False
    if state == "awaitingUsage": return True
    if value["completedTurns"] == 0: return False
    maximum = threshold_amount(value["limit"]["maximumAmount"])
    return (state == "verified" and known < maximum) or (state == "thresholdReached" and known >= maximum)
