#!/usr/bin/env python3
"""Smoke-test the gateway through the SSH tunnel (http://localhost:8080).

No dependencies: uses only the standard library.

    python3 test.py                       # one call per configured model
    python3 test.py --fallback            # force a failover to the next model
    BIFROST_URL=http://host:8080 python3 test.py
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE_URL = os.environ.get("BIFROST_URL", "http://localhost:8080")
def _from_dotenv(name):
    """Read one value from .env next to this script, if present."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".env")
    try:
        with open(path) as f:
            for line in f:
                if line.strip().startswith(f"{name}="):
                    value = line.split("=", 1)[1].strip().strip('"').strip("'")
                    return value or None
    except FileNotFoundError:
        pass
    return None


# Virtual key: Bifrost requires one per request (x-bf-vk header). Create it in
# the dashboard under Governance -> Virtual Keys, then put
# BIFROST_VIRTUAL_KEY=... in .env (or export it when testing from a laptop).
VIRTUAL_KEY = os.environ.get("BIFROST_VIRTUAL_KEY") or _from_dotenv("BIFROST_VIRTUAL_KEY")

# A cheap test model per provider. Only providers enabled in config.json are
# tested. Override with TEST_MODELS="anthropic/claude-haiku-4-5,azure/gpt-4o-mini".
DEFAULT_MODELS = {
    "anthropic": "anthropic/claude-haiku-4-5",
    "openai": "openai/gpt-4o-mini",
    "gemini": "gemini/gemini-2.5-flash",
    "azure": "azure/gpt-4o-mini",
}


def enabled_models():
    if os.environ.get("TEST_MODELS"):
        return [m.strip() for m in os.environ["TEST_MODELS"].split(",") if m.strip()]
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "config.json")
    try:
        with open(path) as f:
            providers = json.load(f).get("providers", {})
    except FileNotFoundError:
        return list(DEFAULT_MODELS.values())
    models = []
    for name, cfg in providers.items():
        if name == "azure":
            aliases = cfg["keys"][0].get("aliases") or {}
            models.append(f"azure/{next(iter(aliases))}" if aliases else DEFAULT_MODELS["azure"])
        elif name in DEFAULT_MODELS:
            models.append(DEFAULT_MODELS[name])
    return models


MODELS = enabled_models()


def chat(model, prompt, fallbacks=None):
    body = {
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": 50,
    }
    if fallbacks:
        body["fallbacks"] = fallbacks
    headers = {"Content-Type": "application/json"}
    if VIRTUAL_KEY:
        headers["x-bf-vk"] = VIRTUAL_KEY
    req = urllib.request.Request(
        f"{BASE_URL}/v1/chat/completions",
        data=json.dumps(body).encode(),
        headers=headers,
    )
    start = time.perf_counter()
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.load(resp)
    ms = (time.perf_counter() - start) * 1000
    text = data["choices"][0]["message"]["content"].strip()
    # Bifrost reports which provider actually served the request.
    provider = data.get("extra_fields", {}).get("provider", "?")
    return f"{provider}/{data.get('model', '?')}", text, ms


def main():
    if "--fallback" in sys.argv:
        # The first model doesn't exist, so Bifrost should fail over.
        attempts = [("openai/this-model-does-not-exist", MODELS)]
    else:
        attempts = [(m, None) for m in MODELS]

    failures = 0
    for model, fallbacks in attempts:
        try:
            served_by, text, ms = chat(model, "Say hi in five words.", fallbacks)
            print(f"OK   {model:<35} -> {served_by} ({ms:.0f} ms): {text}")
        except urllib.error.HTTPError as e:
            failures += 1
            print(f"FAIL {model:<35} HTTP {e.code}: {e.read().decode()[:200]}")
        except urllib.error.URLError as e:
            failures += 1
            print(f"FAIL {model:<35} {e.reason} (is the SSH tunnel open?)")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
