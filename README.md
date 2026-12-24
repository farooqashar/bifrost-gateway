# bifrost-gateway

A self-hosted [Bifrost](https://github.com/maximhq/bifrost) LLM gateway on an Oracle Cloud **Always Free** VM.

One OpenAI-compatible endpoint in front of Anthropic, OpenAI, Gemini and Azure OpenAI / AI Foundry, with failover, load balancing, budgets and request logs. It's a learning setup for comparing Bifrost against LiteLLM.

```
laptop ──ssh tunnel──▶ VM (127.0.0.1:8080) ──▶ Bifrost ──▶ Anthropic / OpenAI / Gemini / Azure
```

Providers turn on automatically: put a key in `.env`, run `python3 render_config.py`, restart. No JSON editing.

The gateway is **never exposed to the internet**. Docker binds it to `127.0.0.1` on the VM, and you reach it through an SSH tunnel. Anyone who could reach it could spend your API credits.

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | Runs Bifrost (multi-arch image, works on Arm) with persistent `data/` |
| `render_config.py` | Builds `config.json` from whichever provider keys are set in `.env` (generated file, git-ignored; holds only `env.VAR` references) |
| `.env.example` | Provider keys (Anthropic, OpenAI, Gemini, Azure), dashboard setup token, optional version pin |
| `setup.sh` | Installs Docker, creates `.env` with a setup token, renders the config, starts the gateway |
| `test.py` | Smoke test via the tunnel, with no dependencies. Tests each enabled provider; `--fallback` demos failover |

### Supported providers

| Provider | `.env` keys | Example model to call |
|---|---|---|
| Anthropic | `ANTHROPIC_API_KEY` | `anthropic/claude-haiku-4-5` |
| OpenAI | `OPENAI_API_KEY` | `openai/gpt-4o-mini` |
| Gemini | `GEMINI_API_KEY` | `gemini/gemini-2.5-flash` |
| Azure OpenAI / AI Foundry | `AZURE_API_KEY`, `AZURE_ENDPOINT`, optional `AZURE_DEPLOYMENTS` | `azure/gpt-4o-mini` |

For Azure, `AZURE_DEPLOYMENTS` maps model names to your deployment names (`gpt-4o-mini=my-mini,gpt-4.1=prod-41`). Leave it blank if your deployments are named after the models.

To add a provider later, run `nano .env` and fill in its key(s), then `python3 render_config.py && sudo docker compose up -d --force-recreate`.

## Cost

| Item | Cost |
|---|---|
| Bifrost | Free (Apache 2.0) |
| Oracle VM | Free: Always Free Ampere A1 allows up to 2 OCPU / 12 GB total; this uses 1 OCPU / 6 GB |
| Public IP, egress | Free (10 TB/month outbound) |
| LLM calls | **Not free**: billed by each provider at normal rates. Use cheap models |

## 1. Create the Oracle VM

In the OCI console: **Compute → Instances → Create instance**

- **Image:** Canonical Ubuntu 24.04 (or 22.04)
- **Shape:** Ampere → `VM.Standard.A1.Flex`, **1 OCPU, 6 GB** (Always Free eligible label)
- **Networking:** default VCN, public subnet, assign a public IPv4 (needed for SSH only)
- **SSH keys:** upload your public key (`~/.ssh/id_ed25519.pub`)
- **Boot volume:** default (≤200 GB total stays free)

If you get *"Out of host capacity"*, try another availability domain or retry later. Don't open any ports beyond 22.

## 2. Deploy

```bash
ssh ubuntu@<VM_PUBLIC_IP>
git clone https://github.com/farooqashar/bifrost-gateway.git
cd bifrost-gateway
./setup.sh                 # installs Docker, creates .env, prints a setup token
nano .env                  # add the API keys you have (any subset)
./setup.sh                 # renders config.json for those providers and starts Bifrost
```

`setup.sh` prints which providers it enabled and which it skipped.

## 3. Connect from your laptop

```bash
ssh -N -L 8080:localhost:8080 ubuntu@<VM_PUBLIC_IP>
```

Leave that running, then:

- **Dashboard:** http://localhost:8080
- **Test:** `python3 test.py` and `python3 test.py --fallback`

### Lock the dashboard

A fresh Bifrost has no password. Even behind the tunnel, set one: **Workspace → Config → Security → Password protect the dashboard**, then enter a username and password and paste `BIFROST_SETUP_TOKEN` from `.env`.

## 4. Use it like OpenAI

```python
from openai import OpenAI

client = OpenAI(base_url="http://localhost:8080/v1", api_key="unused")
r = client.chat.completions.create(
    model="anthropic/claude-haiku-4-5",          # any enabled provider/model
    messages=[{"role": "user", "content": "Hello via Bifrost"}],
    extra_body={"fallbacks": ["openai/gpt-4o-mini", "gemini/gemini-2.5-flash"]},
)
print(r.choices[0].message.content)
```

Drop-in base URLs also exist for native SDKs: `http://localhost:8080/openai`, `/anthropic`, `/genai`.

## Things to try

- **Failover:** `python3 test.py --fallback`, or put a bad key on one provider in the UI
- **Load balancing:** add a second key for one provider with different `weight`s
- **Budgets / virtual keys:** create a virtual key with a $1 budget in the UI, then send `x-bf-vk: <key>` (`BIFROST_VIRTUAL_KEY=... python3 test.py`)
- **Logs:** watch requests, latency and cost in the dashboard
- **Compare with LiteLLM:** same calls, compare config style, UI and overhead

## Operations

```bash
sudo docker compose logs -f          # logs
sudo docker compose pull && sudo docker compose up -d   # upgrade
sudo docker compose down             # stop
```

Config made in the UI is stored in `data/config.db`. Re-running `render_config.py` with changed keys updates those providers' DB copies on the next restart. Removing a key from `.env` stops it being seeded, but a provider already in the database stays until you delete it in the UI.

## Tear down

`sudo docker compose down && rm -rf data`, then terminate the instance **and its boot volume** in the OCI console.
