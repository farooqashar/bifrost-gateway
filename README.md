# bifrost-gateway

A self-hosted [Bifrost](https://github.com/maximhq/bifrost) LLM gateway on an Oracle Cloud **Always Free** VM.

One OpenAI-compatible endpoint in front of OpenAI, Anthropic and Gemini, with failover, load balancing, budgets and request logs. It's a learning setup for comparing Bifrost against LiteLLM.

```
laptop ──ssh tunnel──▶ Oracle VM (127.0.0.1:8080) ──▶ Bifrost ──▶ OpenAI / Anthropic / Gemini
```

The gateway is **never exposed to the internet**. Docker binds it to `127.0.0.1` on the VM, and you reach it through an SSH tunnel. Anyone who could reach it could spend your API credits.

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | Runs Bifrost (multi-arch image, works on Arm) with persistent `data/` |
| `config.json` | Providers and keys (read from env vars). Seeds Bifrost's SQLite config on startup |
| `.env.example` | API keys, dashboard setup token, optional version pin |
| `setup.sh` | Installs Docker, creates `.env` with a setup token, starts the gateway |
| `test.py` | Smoke test via the tunnel, with no dependencies. `--fallback` demos failover |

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
nano .env                  # add the API keys you have
sudo docker compose up -d
```

Remove any provider you don't have a key for from `config.json` (and from `MODELS` in `test.py`).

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
    model="anthropic/claude-haiku-4-5",          # any provider/model in config.json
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

Config made in the UI is stored in `data/config.db`. Editing an entry in `config.json` overwrites that entry's DB copy on the next restart.

## Tear down

`sudo docker compose down && rm -rf data`, then terminate the instance **and its boot volume** in the OCI console.
