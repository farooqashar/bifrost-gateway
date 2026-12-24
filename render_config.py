#!/usr/bin/env python3
"""Build config.json from whichever provider keys are set in .env.

Add a key to .env, run this, restart Bifrost: that provider is enabled.
Leave a key blank: that provider is left out. No editing JSON by hand.

    python3 render_config.py
    sudo docker compose up -d --force-recreate

config.json only holds "env.VAR" references, never the keys themselves.
"""
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def load_env(path):
    env = {}
    if path.exists():
        for line in path.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            v = v.strip()
            if v.startswith("#"):  # "KEY=   # comment" means blank
                v = ""
            env[k.strip()] = v.strip('"').strip("'")
    env.update({k: v for k, v in os.environ.items() if k not in env})
    return env


def simple(provider, var):
    """Provider that just needs one API key."""
    return {
        "keys": [{
            "name": f"{provider}-key-1",
            "value": f"env.{var}",
            "models": ["*"],
            "weight": 1.0,
        }]
    }


def azure(env):
    """Azure OpenAI / Azure AI Foundry.

    AZURE_DEPLOYMENTS maps model names to your deployment names, e.g.
    "gpt-4o-mini=my-mini,gpt-4.1=prod-41". If blank, the model name you
    send is used as the deployment name.
    """
    aliases = {}
    for pair in filter(None, (p.strip() for p in env.get("AZURE_DEPLOYMENTS", "").split(","))):
        if "=" not in pair:
            sys.exit(f"AZURE_DEPLOYMENTS entry '{pair}' must look like model=deployment")
        model, deployment = (s.strip() for s in pair.split("=", 1))
        aliases[model] = deployment
    key = {
        "name": "azure-key-1",
        "value": "env.AZURE_API_KEY",
        "models": ["*"],
        "weight": 1.0,
        "azure_key_config": {"endpoint": "env.AZURE_ENDPOINT"},
    }
    if aliases:
        key["aliases"] = aliases
    return {"keys": [key]}


# provider -> (env vars that must all be set, builder)
PROVIDERS = {
    "anthropic": (["ANTHROPIC_API_KEY"], lambda env: simple("anthropic", "ANTHROPIC_API_KEY")),
    "openai": (["OPENAI_API_KEY"], lambda env: simple("openai", "OPENAI_API_KEY")),
    "gemini": (["GEMINI_API_KEY"], lambda env: simple("gemini", "GEMINI_API_KEY")),
    "azure": (["AZURE_API_KEY", "AZURE_ENDPOINT"], azure),
}


def main():
    env = load_env(HERE / ".env")
    providers, skipped = {}, []
    for name, (required, build) in PROVIDERS.items():
        if all(env.get(v) for v in required):
            providers[name] = build(env)
        else:
            skipped.append(f"{name} (needs {' + '.join(required)})")

    if not providers:
        sys.exit("No provider keys found in .env. Add at least one, then re-run.")

    config = {
        "$schema": "https://www.getbifrost.ai/schema",
        "client": {"drop_excess_requests": False},
        "providers": providers,
        "config_store": {"enabled": True, "type": "sqlite", "config": {"path": "./config.db"}},
    }

    governance = {}
    # Dashboard login from .env instead of the setup form
    if env.get("BIFROST_ADMIN_USERNAME") and env.get("BIFROST_ADMIN_PASSWORD"):
        auth = {
            "is_enabled": True,
            "admin_username": "env.BIFROST_ADMIN_USERNAME",
            "admin_password": "env.BIFROST_ADMIN_PASSWORD",
        }
        if env.get("BIFROST_SETUP_TOKEN"):
            auth["setup_token"] = "env.BIFROST_SETUP_TOKEN"
        governance["auth_config"] = auth
        print("Dashboard login: from .env (BIFROST_ADMIN_USERNAME)")
    # A virtual key that can use every enabled provider
    if env.get("BIFROST_VIRTUAL_KEY"):
        governance["virtual_keys"] = [{
            "id": "vk-default",
            "name": "default",
            "value": "env.BIFROST_VIRTUAL_KEY",
            "is_active": True,
            "allow_all_providers": True,
        }]
        print("Virtual key:     from .env (BIFROST_VIRTUAL_KEY)")
    if governance:
        config["governance"] = governance
    (HERE / "config.json").write_text(json.dumps(config, indent=2) + "\n")
    print("Enabled: ", ", ".join(providers))
    if skipped:
        print("Skipped: ", "; ".join(skipped))
    print("Wrote config.json. Restart with: sudo docker compose up -d --force-recreate")


if __name__ == "__main__":
    main()
