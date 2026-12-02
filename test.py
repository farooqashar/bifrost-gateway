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
# Virtual key, only needed if you turn on governance / virtual keys in the UI.
VIRTUAL_KEY = os.environ.get("BIFROST_VIRTUAL_KEY")

# provider/model, matching config.json. Remove any you don't have keys for.
MODELS = [
    "openai/gpt-4o-mini",
    "anthropic/claude-haiku-4-5",
    "gemini/gemini-2.5-flash",
]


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
