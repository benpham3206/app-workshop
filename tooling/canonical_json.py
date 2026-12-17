"""RFC 8785 bytes for the factory and the generated app's plan check."""

import json
import math
from decimal import Decimal


def _number(value):
    try:
        number = float(value)
    except OverflowError:
        raise ValueError("Each number must fit in a finite double.") from None
    if not math.isfinite(number):
        raise ValueError("Each number must fit in a finite double.")
    if number == 0:
        return "0"

    # repr supplies the shortest round-trip digits. ECMAScript moves the decimal
    # point for exponents -6 through 20 and never pads the exponent with zeros.
    shortest = repr(number)
    digits, separator, power = shortest.partition("e")
    if not separator:
        return digits.removesuffix(".0")
    exponent = int(power)
    if -6 <= exponent < 21:
        return format(Decimal(shortest), "f")
    return f"{digits}e{exponent:+d}"


def _text(value) -> str:
    if isinstance(value, dict):
        keys = sorted(value, key=lambda key: key.encode("utf-16-be"))
        return "{" + ",".join(_text(key) + ":" + _text(value[key]) for key in keys) + "}"
    if isinstance(value, list):
        return "[" + ",".join(_text(item) for item in value) + "]"
    if type(value) in (int, float):
        return _number(value)
    return json.dumps(value, ensure_ascii=False)


def canonical(value):
    try:
        return _text(value).encode("utf-8")
    except UnicodeEncodeError:
        raise ValueError("A string or key contains a lone Unicode surrogate.") from None
