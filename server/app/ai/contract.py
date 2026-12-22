import json
import os
from functools import lru_cache
from pathlib import Path
from typing import Iterator

CONTRACT_ENV_KEY = "EG_AI_CONTRACT_PATH"


def _candidate_paths() -> Iterator[Path]:
    env_path = os.environ.get(CONTRACT_ENV_KEY)
    if env_path:
        yield Path(env_path)
    here = Path(__file__).resolve()
    # Repo layout: <root>/server/app/ai/contract.py -> <root>/shared/ai-contract.json
    yield here.parents[3] / "shared" / "ai-contract.json"
    # Container layout: /app/app/ai/contract.py -> /app/ai-contract.json
    yield here.parents[2] / "ai-contract.json"


@lru_cache(maxsize=1)
def load_contract() -> dict:
    for path in _candidate_paths():
        if path.is_file():
            return json.loads(path.read_text(encoding="utf-8"))
    raise FileNotFoundError(
        "shared/ai-contract.json not found (set {} or keep the shared/ directory next to server/)".format(CONTRACT_ENV_KEY)
    )
