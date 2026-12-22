from typing import Any, Dict, List

from .contract import load_contract

_CONTRACT = load_contract()

PROMPT_VERSION = _CONTRACT["prompt_version"]
ANNOTATION_TYPES = list(_CONTRACT["annotation_types"])
SYSTEM_PROMPT = _CONTRACT["system_prompt"]
USER_PROMPT_TEMPLATE = _CONTRACT["user_prompt_template"]


def format_number(value: Any) -> str:
    v = float(value)
    if v == round(v):
        return str(int(round(v)))
    return "{:.1f}".format(v)


def build_user_prompt(text: str, sentences: list, dimensions: list, task: dict) -> str:
    word_limit = task.get("word_limit")
    word_limit_line = "字数要求：约 {} 字\n".format(word_limit) if word_limit else ""
    dimension_lines = "\n".join(
        "- {key} / {name} / {max_score} / {desc}".format(
            key=d["key"],
            name=d["name"],
            max_score=format_number(d["max_score"]),
            desc=d.get("description", ""),
        )
        for d in dimensions
    )
    sentence_lines = "\n".join(
        "[{sid}] {text}".format(sid=s["sentence_id"], text=s["text"]) for s in sentences
    )
    return USER_PROMPT_TEMPLATE.format(
        title=task.get("title") or "（未提供）",
        grade=task.get("grade") or "（未提供）",
        genre=task.get("genre") or "（未提供）",
        word_limit_line=word_limit_line,
        dimension_lines=dimension_lines,
        sentence_lines=sentence_lines,
        text=text,
    )
