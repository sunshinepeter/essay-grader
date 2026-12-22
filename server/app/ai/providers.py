import base64
import json
import mimetypes
import os
import re
from typing import Any, Dict, List, Tuple

import httpx

from ..config import settings
from .contract import load_contract
from .prompts import SYSTEM_PROMPT, build_user_prompt

TYPO_MAP = {
    "因该": "应该",
    "以经": "已经",
    "在见": "再见",
    "做业": "作业",
    "幸苦": "辛苦",
    "刻服": "克服",
    "坚难": "艰难",
    "一但": "一旦",
    "既使": "即使",
    "迫不急待": "迫不及待",
    "一如继往": "一如既往",
    "再接再励": "再接再厉",
    "走头无路": "走投无路",
}

_SENTENCE_ENDINGS = ("。", "！", "？", "!", "?", "…", "；", ";")


def _strip_code_fence(content: str) -> str:
    content = content.strip()
    m = re.match(r"^```(?:json)?\s*(.*?)\s*```$", content, re.DOTALL)
    return m.group(1) if m else content


class MockLLMProvider:
    """Deterministic offline provider used for development, demos and tests."""

    name = "mock-llm"

    def correct(self, payload: Dict[str, Any]) -> Tuple[Dict[str, Any], Dict[str, Any]]:
        from .validation import split_paragraphs

        text: str = payload["text"]
        sentences: List[Dict[str, str]] = payload["sentences"]
        dimensions: List[Dict[str, Any]] = payload["dimensions"]
        task: Dict[str, Any] = payload.get("task") or {}

        annotations: List[Dict[str, Any]] = []
        seen_ranhou = False
        for idx, sent in enumerate(sentences):
            stext = sent["text"]
            sid = sent["sentence_id"]
            core = stext.rstrip("".join(_SENTENCE_ENDINGS) + "”’\"'）)")
            has_ending = stext.rstrip("”’\"'）)").endswith(_SENTENCE_ENDINGS)

            for wrong, right in TYPO_MAP.items():
                if wrong in stext:
                    annotations.append(
                        {
                            "sentence_id": sid,
                            "quote": stext,
                            "type": "错别字",
                            "severity": "error",
                            "problem": "“{}”是错别字".format(wrong),
                            "suggestion": "应写作“{}”。".format(right),
                            "revised": stext.replace(wrong, right),
                        }
                    )
            if not has_ending:
                annotations.append(
                    {
                        "sentence_id": sid,
                        "quote": stext,
                        "type": "标点",
                        "severity": "warning",
                        "problem": "句末缺少标点符号",
                        "suggestion": "在句末补充合适的标点。",
                        "revised": stext + "。",
                    }
                )
            if stext.count("然后") >= 2 and not seen_ranhou:
                seen_ranhou = True
                annotations.append(
                    {
                        "sentence_id": sid,
                        "quote": stext,
                        "type": "用词不当",
                        "severity": "warning",
                        "problem": "一句话中多次使用“然后”，显得口语化",
                        "suggestion": "用“接着、随后、之后”等词替换，或调整句子顺序。",
                        "revised": stext.replace("然后", "接着", 1),
                    }
                )
            if idx < len(sentences) - 1 and len(core) <= 8:
                annotations.append(
                    {
                        "sentence_id": sid,
                        "quote": stext,
                        "type": "内容空泛",
                        "severity": "suggestion",
                        "problem": "句子较短，信息量不足",
                        "suggestion": "可以补充具体细节、动作或感受，让内容更充实。",
                        "revised": "",
                    }
                )
            if len(annotations) >= 10:
                break

        if not annotations and sentences:
            longest = max(sentences, key=lambda s: len(s["text"]))
            annotations.append(
                {
                    "sentence_id": longest["sentence_id"],
                    "quote": longest["text"],
                    "type": "修辞建议",
                    "severity": "suggestion",
                    "problem": "表达较平实",
                    "suggestion": "可以尝试加入比喻、拟人等修辞手法，让描写更生动。",
                    "revised": "",
                }
            )

        counts = {
            "typo": sum(1 for a in annotations if a["type"] == "错别字"),
            "punct": sum(1 for a in annotations if a["type"] == "标点"),
            "lang": sum(1 for a in annotations if a["type"] in ("用词不当", "语病")),
            "content": sum(1 for a in annotations if a["type"] in ("内容空泛", "修辞建议")),
        }
        chars = len(re.sub(r"\s+", "", text))
        paragraphs = len(split_paragraphs(text))
        structure_bonus = 0.12 if paragraphs >= 3 else (0.05 if paragraphs == 2 else 0.0)

        ratios = {
            "content": max(0.5, min(0.95, 0.72 + min(0.18, chars / 600 * 0.18) - 0.03 * counts["content"])),
            "structure": max(0.5, min(0.95, 0.68 + structure_bonus)),
            "language": max(0.5, min(0.95, 0.84 - 0.05 * counts["lang"])),
            "mechanics": max(0.4, min(0.98, 0.92 - 0.08 * counts["typo"] - 0.04 * counts["punct"])),
            "handwriting": 0.85,
        }
        dim_comments = {
            "content": "能够围绕题目展开叙述，中心基本明确。",
            "structure": "段落划分合理，层次基本清楚。",
            "language": "语句总体通顺，个别用词可以更准确。",
            "mechanics": "存在少量错别字或标点问题，注意检查。",
            "handwriting": "书写较工整，卷面较整洁。",
        }
        scores: Dict[str, Dict[str, Any]] = {}
        for d in dimensions:
            key = d["key"]
            max_score = float(d["max_score"])
            ratio = ratios.get(key, 0.75)
            score = round(ratio * max_score * 2) / 2
            scores[key] = {
                "score": max(0.0, min(max_score, score)),
                "max": max_score,
                "comment": dim_comments.get(key, "整体表现符合要求。"),
                "evidence": [],
            }

        title = task.get("title") or "本文"
        summary = (
            "《{}》全文约 {} 字，共 {} 段。文章能够围绕中心展开，内容真实自然，"
            "段落层次基本清楚，语句总体通顺。{}全篇仍有可以提升的地方，"
            "建议结合批注逐句修改，特别是注意用词准确和标点规范，并适当增加细节描写，"
            "让情感表达更饱满。完成修改后可以再通读一遍，检查语句是否连贯。"
        ).format(
            title,
            chars,
            paragraphs,
            "共发现 {} 处需要修改的地方。".format(len(annotations)) if annotations else "",
        )
        strengths = ["能够围绕题目展开叙述，情感真实。"]
        if chars >= 150:
            strengths.append("篇幅达到要求，内容较充实。")
        if paragraphs >= 3:
            strengths.append("分段合理，结构清晰。")

        improvements: List[str] = []
        if counts["typo"]:
            improvements.append("注意消灭错别字，写完后通读检查。")
        if counts["lang"]:
            improvements.append("减少“然后”等口头语反复使用，丰富连接词。")
        if counts["punct"]:
            improvements.append("句子末尾不要漏标点，长句注意使用逗号断句。")
        if counts["content"]:
            improvements.append("补充动作、神态、心理等细节描写，避免内容空泛。")
        if not improvements:
            improvements.append("可以在开头点题、结尾升华主题，让文章更有感染力。")

        result = {
            "annotations": annotations,
            "scores": scores,
            "summary": summary,
            "strengths": strengths,
            "improvements": improvements,
            "nextSteps": "建议按批注逐句修改后再通读一遍，并积累 3-5 个词语或句子用于下次写作。",
        }
        usage = {"prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0, "provider": self.name}
        return result, usage


class OpenAICompatibleProvider:
    """Calls an OpenAI-compatible /chat/completions endpoint with JSON output."""

    def __init__(self) -> None:
        self._llm_cfg = load_contract()["llm"]

    def _chat(self, messages: List[Dict[str, Any]], json_mode: bool = True) -> Tuple[str, Dict[str, Any]]:
        url = settings.llm_base_url.rstrip("/") + "/chat/completions"
        headers = {
            "Authorization": "Bearer {}".format(settings.llm_api_key),
            "Content-Type": "application/json",
        }
        body: Dict[str, Any] = {
            "model": settings.llm_model,
            "temperature": self._llm_cfg["temperature"],
            "messages": messages,
        }
        if json_mode:
            body["response_format"] = self._llm_cfg["response_format"]
        resp = httpx.post(url, headers=headers, json=body, timeout=settings.llm_timeout_sec)
        if json_mode and resp.status_code in (400, 422):
            # Some compatible providers reject response_format; retry without it and rely on the prompt.
            body.pop("response_format", None)
            resp = httpx.post(url, headers=headers, json=body, timeout=settings.llm_timeout_sec)
        resp.raise_for_status()
        data = resp.json()
        content = data["choices"][0]["message"]["content"]
        usage = dict(data.get("usage") or {})
        usage.setdefault("provider", settings.llm_model)
        return content, usage

    def correct(self, payload: Dict[str, Any]) -> Tuple[Dict[str, Any], Dict[str, Any]]:
        if not settings.llm_api_key:
            raise RuntimeError("EG_LLM_API_KEY is not configured")
        user_prompt = build_user_prompt(
            payload["text"], payload["sentences"], payload["dimensions"], payload.get("task") or {}
        )
        messages: List[Dict[str, Any]] = [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_prompt},
        ]
        max_attempts = 1 + max(0, int(self._llm_cfg.get("max_parse_retries", 0)))
        last_error: Exception = ValueError("model returned no valid JSON")
        for _ in range(max_attempts):
            content, usage = self._chat(messages)
            try:
                parsed = json.loads(_strip_code_fence(content))
            except (TypeError, ValueError) as exc:
                last_error = exc
                continue
            if isinstance(parsed, dict):
                return parsed, usage
            last_error = ValueError("model JSON output is not an object")
        if self._llm_cfg.get("degrade_to_scores_and_summary", False):
            degraded_messages = messages + [
                {"role": "user", "content": self._llm_cfg["degraded_instruction"]}
            ]
            content, usage = self._chat(degraded_messages)
            parsed = json.loads(_strip_code_fence(content))
            if not isinstance(parsed, dict):
                raise last_error
            parsed["annotations"] = []
            usage["degraded"] = True
            return parsed, usage
        raise last_error


def get_llm_provider():
    provider = (settings.llm_provider or "mock").lower()
    if provider == "mock":
        return MockLLMProvider()
    if provider in ("openai", "openai_compatible"):
        return OpenAICompatibleProvider()
    raise ValueError("Unknown LLM provider: {}".format(provider))


# ---------------------------------------------------------------------------
# OCR providers
# ---------------------------------------------------------------------------

MOCK_OCR_SAMPLE = (
    "我的暑假生活\n"
    "今年暑假，我回到了乡下奶奶家。那里的天很蓝，水很清。"
    "我和小伙伴们在河边玩耍，然后捉迷藏，然后在夕阳下回家。"
    "奶奶做的饭菜很香，我因该多帮奶奶做家务。"
    "这个暑假让我很难忘"
)


class MockOCRProvider:
    name = "mock-ocr"

    def recognize(self, image_paths: List[str]) -> str:
        for path in image_paths:
            base = os.path.splitext(os.path.basename(path))[0]
            m = re.search(r"([\u4e00-\u9fff]{2,4})(?:[._\-\s]|$)", base)
            if m:
                return "姓名：{}\n{}".format(m.group(1), MOCK_OCR_SAMPLE)
        return "姓名：王小明\n" + MOCK_OCR_SAMPLE


class OpenAICompatibleVisionOCRProvider:
    """Transcribe handwritten essay photos with a vision-capable chat model."""

    name = "openai-vision-ocr"

    def recognize(self, image_paths: List[str]) -> str:
        if not settings.llm_api_key:
            raise RuntimeError("EG_LLM_API_KEY is not configured")
        content: List[Dict[str, Any]] = [
            {
                "type": "text",
                "text": (
                    "请把图片中的手写作文逐字转写为文本，保留段落换行；"
                    "如果图片中有学生姓名、班级等信息，请保留在第一行（例如「姓名：张三」）。"
                    "只输出转写文本，不要添加任何解释。"
                ),
            }
        ]
        for path in image_paths:
            mime = mimetypes.guess_type(path)[0] or "image/jpeg"
            with open(path, "rb") as f:
                b64 = base64.b64encode(f.read()).decode("ascii")
            content.append(
                {"type": "image_url", "image_url": {"url": "data:{};base64,{}".format(mime, b64)}}
            )
        url = settings.llm_base_url.rstrip("/") + "/chat/completions"
        resp = httpx.post(
            url,
            headers={
                "Authorization": "Bearer {}".format(settings.llm_api_key),
                "Content-Type": "application/json",
            },
            json={"model": settings.llm_model, "temperature": 0, "messages": [{"role": "user", "content": content}]},
            timeout=settings.llm_timeout_sec,
        )
        resp.raise_for_status()
        return resp.json()["choices"][0]["message"]["content"].strip()


def get_ocr_provider():
    provider = (settings.ocr_provider or "mock").lower()
    if provider == "mock":
        return MockOCRProvider()
    if provider in ("openai_vision", "vision"):
        return OpenAICompatibleVisionOCRProvider()
    raise ValueError("Unknown OCR provider: {}".format(provider))
