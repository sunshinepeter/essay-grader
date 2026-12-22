import json
from pathlib import Path

import pytest

from app.ai import providers
from app.ai.contract import load_contract
from app.ai.prompts import ANNOTATION_TYPES, PROMPT_VERSION, SYSTEM_PROMPT, build_user_prompt
from app.ai.validation import build_sentences, validate_ai_output
from app.config import settings
from app.constants import DEFAULT_DIMENSIONS

FIXTURE_PATH = Path(__file__).resolve().parents[2] / "shared" / "fixtures" / "sample_essay.json"


def _load_fixture() -> dict:
    return json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))


def test_contract_file_is_shared_single_source():
    contract = load_contract()
    assert contract["prompt_version"] == PROMPT_VERSION == "v1"
    assert contract["system_prompt"] == SYSTEM_PROMPT
    assert contract["annotation_types"] == ANNOTATION_TYPES
    assert contract["severities"] == ["error", "warning", "suggestion"]
    assert contract["execution_modes"] == ["server", "local"]
    assert contract["output_schema"]["properties"]["annotations"]["items"]["properties"]["type"]["enum"] == ANNOTATION_TYPES
    assert contract["handwriting_dimension_key"] == "handwriting"
    assert contract["llm"]["max_parse_retries"] == 2
    assert contract["scoring"]["step"] == 0.5


def test_default_dimensions_come_from_contract():
    contract = load_contract()
    assert [d["key"] for d in DEFAULT_DIMENSIONS] == [d["key"] for d in contract["default_dimensions"]]
    for server_dim, contract_dim in zip(DEFAULT_DIMENSIONS, contract["default_dimensions"]):
        assert server_dim["name"] == contract_dim["name"]
        assert float(server_dim["max_score"]) == float(contract_dim["max_score"])
        assert server_dim["description"] == contract_dim["description"]


def test_replay_fixture_matches_server_validation():
    fixture = _load_fixture()
    inp = fixture["input"]
    sentences = build_sentences(inp["text"])
    assert sentences == inp["sentences"]

    prompt = build_user_prompt(inp["text"], sentences, inp["dimensions"], inp["task"])
    assert prompt == fixture["expected_user_prompt"]

    validated = validate_ai_output(fixture["raw_llm_output"], inp["text"], inp["dimensions"])
    assert validated == fixture["expected"]


class _FakeResponse:
    def __init__(self, content: str, status_code: int = 200):
        self.status_code = status_code
        self._content = content

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError("HTTP {}".format(self.status_code))

    def json(self):
        return {
            "choices": [{"message": {"content": self._content}}],
            "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
        }


def test_openai_provider_retries_then_degrades(monkeypatch):
    contract = load_contract()
    max_retries = int(contract["llm"]["max_parse_retries"])
    fixture = _load_fixture()
    inp = fixture["input"]
    payload = {
        "text": inp["text"],
        "sentences": build_sentences(inp["text"]),
        "dimensions": inp["dimensions"],
        "task": inp["task"],
    }

    calls = []
    contents = ["这不是 JSON"] * (1 + max_retries) + [
        json.dumps({"scores": {"content": {"score": 20, "comment": "ok"}}, "summary": "降级总评"}, ensure_ascii=False)
    ]

    def fake_post(url, headers=None, json=None, timeout=None):
        calls.append(json)
        return _FakeResponse(contents[len(calls) - 1])

    monkeypatch.setattr(providers.httpx, "post", fake_post)
    monkeypatch.setattr(settings, "llm_api_key", "test-key")
    monkeypatch.setattr(settings, "llm_model", "test-model")

    parsed, usage = providers.OpenAICompatibleProvider().correct(payload)
    assert len(calls) == 1 + max_retries + 1
    assert parsed["annotations"] == []
    assert parsed["summary"] == "降级总评"
    assert usage["degraded"] is True
    assert calls[-1]["messages"][-1]["content"] == contract["llm"]["degraded_instruction"]


def test_openai_provider_accepts_fenced_json(monkeypatch):
    fixture = _load_fixture()
    inp = fixture["input"]
    payload = {
        "text": inp["text"],
        "sentences": build_sentences(inp["text"]),
        "dimensions": inp["dimensions"],
        "task": inp["task"],
    }
    fenced = "```json\n" + json.dumps(fixture["raw_llm_output"], ensure_ascii=False) + "\n```"
    calls = []

    def fake_post(url, headers=None, json=None, timeout=None):
        calls.append(json)
        return _FakeResponse(fenced)

    monkeypatch.setattr(providers.httpx, "post", fake_post)
    monkeypatch.setattr(settings, "llm_api_key", "test-key")
    monkeypatch.setattr(settings, "llm_model", "test-model")

    parsed, usage = providers.OpenAICompatibleProvider().correct(payload)
    assert len(calls) == 1
    assert parsed["scores"]["content"]["score"] == 26.3
    assert "degraded" not in usage
    validated = validate_ai_output(parsed, inp["text"], inp["dimensions"])
    assert validated == fixture["expected"]
