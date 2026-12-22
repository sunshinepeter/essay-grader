from .ai.contract import load_contract


def _default_dimensions():
    dims = []
    for d in load_contract()["default_dimensions"]:
        dims.append(
            {
                "key": d["key"],
                "name": d["name"],
                "max_score": d["max_score"],
                "weight": float(d.get("weight", 1.0)),
                "description": d.get("description", ""),
            }
        )
    return dims


DEFAULT_DIMENSIONS = _default_dimensions()
