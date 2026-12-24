# bifrost-gateway

A self-hosted [Bifrost](https://github.com/maximhq/bifrost) LLM gateway that deploys the same way on any small Ubuntu/Debian VM: Oracle Cloud, GCP, Linode/Akamai, or anything else.

One OpenAI-compatible endpoint in front of Anthropic, OpenAI, Gemini and Azure OpenAI / AI Foundry, with failover, load balancing, budgets and request logs. It's a learning setup for comparing Bifrost against LiteLLM.

```
laptop ──ssh tunnel──▶ VM (127.0.0.1:8080) ──▶ Bifrost ──▶ Anthropic / OpenAI / Gemini / Azure
```

- **Providers turn on automatically:** put a key in `.env`, re-run `./setup.sh`. No JSON editing.
- **Moving servers is two commands:** `./backup.sh` on the old host, `./backup.sh restore` on the new one.
- **Never exposed to the internet:** Docker binds it to `127.0.0.1` and you reach it through an SSH tunnel. Anyone who could reach it could spend your API credits.

## Files

| File | Purpose |
|---|---|
| `setup.sh` | Idempotent setup for any Ubuntu/Debian VM: adds swap on tiny VMs, installs Docker, creates `.env` with a setup token, renders the config, starts Bifrost |
| `render_config.py` | Builds `config.json` from whichever provider keys are set in `.env` (generated file, git-ignored; holds only `env.VAR` references) |
| `backup.sh` | Backs up `.env` + `data/` into one archive, and restores it on a new server |
| `docker-compose.yml` | Runs Bifrost (multi-arch image: Arm and x86) with persistent `data/`, bound to localhost |
| `.env.example` | Provider keys, dashboard setup token, optional version pin |
| `test.py` | Dependency-free smoke test of each enabled provider; `--fallback` demos failover |

## Supported providers

| Provider | `.env` keys | Example model to call |
|---|---|---|
| Anthropic | `ANTHROPIC_API_KEY` | `anthropic/claude-haiku-4-5` |
| OpenAI | `OPENAI_API_KEY` | `openai/gpt-4o-mini` |
| Gemini | `GEMINI_API_KEY` | `gemini/gemini-2.5-flash` |
| Azure OpenAI / AI Foundry | `AZURE_API_KEY`, `AZURE_ENDPOINT`, optional `AZURE_DEPLOYMENTS` | `azure/gpt-4o-mini` |

- **Azure:** `AZURE_DEPLOYMENTS` maps model names to your deployment names (`gpt-4o-mini=my-mini,gpt-4.1=prod-41`). Leave it blank if your deployments are named after the models.
- **Gemini on Google Cloud credits:** create the key in AI Studio on a project linked to your GCP billing account, so calls draw on credits instead of the free-tier quota.

## 1. Get a VM

Any Ubuntu 22.04/24.04 or Debian 12 VM with SSH access works. Bifrost is light: 1 GB RAM is enough (setup adds swap).

| Host | Shape | Notes |
|---|---|---|
| Oracle Cloud | `VM.Standard.A1.Flex` (Arm), 1–2 OCPU / 6–12 GB | Always Free. Often "Out of host capacity": try other availability domains, or upgrade to Pay As You Go (A1 stays free) |
| Oracle Cloud | `VM.Standard.E5.Flex` (x86) | Paid; fine on trial credits |
| GCP | `e2-micro` in us-east1 / us-central1 / us-west1, 30 GB standard disk | Free tier VM. An external IPv4 costs ~$3.65/month |
| Linode / Akamai | Nanode 1 GB | ~$5/month |

Give it a public IPv4 for SSH, and open **no ports besides 22**. Pick the x86 image for x86 shapes and the `aarch64` image for Arm shapes.

Add it to `~/.ssh/config` on your laptop:

```
Host my-bifrost-host
  HostName <PUBLIC_IP>
  User ubuntu              # ubuntu on Oracle/Ubuntu images; your username on GCP; root on Linode
  IdentityFile ~/.ssh/<key>
  IdentitiesOnly yes
```

## 2. Deploy

```bash
ssh my-bifrost-host
sudo apt-get update && sudo apt-get install -y git   # Debian images may not have git
git clone https://github.com/farooqashar/bifrost-gateway.git
cd bifrost-gateway
./setup.sh        # installs Docker, creates .env with a dashboard login and virtual key
nano .env         # fill in any subset of provider keys
./setup.sh        # renders config.json for those providers and starts Bifrost
python3 test.py   # smoke test from the server itself
```

`setup.sh` prints which providers it enabled and which it skipped. Re-run it any time you change `.env`.

## 3. Connect from your laptop

```bash
ssh -N -L 8080:localhost:8080 my-bifrost-host
```

Leave that running, then open the **dashboard** at http://localhost:8080.

Log in with the username and password from `.env` on the server (`grep ADMIN .env`). Save them in your password manager.

`setup.sh` generates three things into `.env` the first time, and never overwrites values you set:

| `.env` value | What it's for |
|---|---|
| `BIFROST_ADMIN_USERNAME` / `BIFROST_ADMIN_PASSWORD` | Dashboard login (default username `admin`, random password) |
| `BIFROST_VIRTUAL_KEY` | Sent by apps as the `x-bf-vk` header. Bifrost rejects requests without one (`401 virtual_key_required`). This key can use every enabled provider; make extra keys with their own budgets in the dashboard under **Governance → Virtual Keys** |
| `BIFROST_SETUP_TOKEN` | Only needed if you create the admin account in the dashboard form instead |

### Reset the dashboard login

Edit `BIFROST_ADMIN_USERNAME` / `BIFROST_ADMIN_PASSWORD` in `.env` (or blank the password to get a new random one), then rebuild the config database. Request logs are kept; changes you made in the dashboard UI are lost, while everything from `.env` is re-seeded:

```bash
sudo docker compose down
sudo rm -f data/config.db
./setup.sh
grep ADMIN .env
```

## 4. Use it like OpenAI

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://localhost:8080/v1",
    api_key="unused",
    default_headers={"x-bf-vk": "<your-virtual-key>"},
)
r = client.chat.completions.create(
    model="anthropic/claude-haiku-4-5",          # any enabled provider/model
    messages=[{"role": "user", "content": "Hello via Bifrost"}],
    extra_body={"fallbacks": ["gemini/gemini-2.5-flash", "azure/gpt-4o-mini"]},
)
print(r.choices[0].message.content)
```

Drop-in base URLs also exist for native SDKs: `http://localhost:8080/openai`, `/anthropic`, `/genai`.

With curl:

```bash
curl localhost:8080/v1/chat/completions -H "Content-Type: application/json" -H "x-bf-vk: <your-virtual-key>" \
  -d '{"model":"anthropic/claude-haiku-4-5","messages":[{"role":"user","content":"hi"}]}'
```

To run `test.py` from your laptop through the tunnel, pass the key and models since the laptop has no `.env` or `config.json`: `BIFROST_VIRTUAL_KEY=... TEST_MODELS=anthropic/claude-haiku-4-5 python3 test.py`.

## Public URL (optional)

By default only you can reach Bifrost, through the SSH tunnel. To call it from hosted apps (Cloudflare Workers, Vercel, a Discord bot), give it a public HTTPS URL with a **Cloudflare Tunnel**. The server connects outbound to Cloudflare, so no ports are opened. Every request still needs your virtual key (`x-bf-vk`).

### Quick test URL (no account, temporary)

```bash
sudo docker run --rm --network bifrost-gateway_default cloudflare/cloudflared:latest \
  tunnel --no-autoupdate --url http://bifrost:8080
```

It prints a random `https://<words>.trycloudflare.com` URL that works until you press Ctrl+C. This exposes the dashboard too (still behind its login), so use it for testing only.

### Permanent URL on your own domain

Needs a domain whose DNS is on Cloudflare.

1. Cloudflare dashboard → **Zero Trust → Networks → Tunnels → Create a tunnel → Cloudflared**, name it `bifrost`.
2. On the install step pick **Docker** and copy the token (the long string after `--token`). Don't run their command.
3. **Public hostname:** subdomain `llm`, your domain, **Path** `^/v1/`, service type **HTTP**, URL `bifrost:8080`. The path rule keeps the dashboard off the internet; only the API is public.
4. On the server: add `CLOUDFLARE_TUNNEL_TOKEN=<token>` to `.env` and run `./setup.sh`.

Then call `https://llm.<your-domain>/v1/chat/completions` with the `x-bf-vk` header. To turn it off, blank the token and re-run `./setup.sh`.

Moving servers? The tunnel token is in `.env`, so `backup.sh` carries it over and the same URL follows the gateway.

## Move to a new server

Your dashboard login, virtual keys, budgets and logs live in `data/`; your API keys live in `.env`. Move both:

```bash
# old server
cd bifrost-gateway && ./backup.sh          # writes bifrost-backup-<date>.tgz

# laptop
scp old-host:bifrost-gateway/bifrost-backup-*.tgz .
scp bifrost-backup-*.tgz new-host:

# new server
sudo apt-get update && sudo apt-get install -y git
git clone https://github.com/farooqashar/bifrost-gateway.git && cd bifrost-gateway
./backup.sh restore ~/bifrost-backup-*.tgz
./setup.sh
```

Then point your tunnel at the new host, check it works, delete the old server, and delete stray backup copies. They contain your API keys.

Starting fresh instead? Skip the backup: clone, `./setup.sh`, fill in `.env`, `./setup.sh`.

## Things to try

- **Failover:** `python3 test.py --fallback`, or put a bad key on one provider in the UI
- **Load balancing:** add a second key for one provider with different `weight`s
- **Budgets:** give a second virtual key a $1 budget and watch Bifrost block it once spent
- **Logs:** watch requests, latency and cost in the dashboard
- **Compare with LiteLLM:** same calls, compare config style, UI and overhead

## Operations

```bash
sudo docker compose logs -f                              # logs
sudo docker compose pull && sudo docker compose up -d    # upgrade Bifrost
git pull && ./setup.sh                                   # update this repo's setup
sudo docker compose down                                 # stop
```

Config made in the UI is stored in `data/config.db`. Re-running `setup.sh` with changed keys updates those providers' DB copies. Removing a key from `.env` stops it being seeded, but a provider already in the database stays until you delete it in the UI.

## Cost

| Item | Cost |
|---|---|
| Bifrost | Free (Apache 2.0) |
| VM | Free on Oracle A1 or GCP e2-micro free tiers; otherwise a few dollars a month |
| LLM calls | **Not free**: billed by each provider at normal rates. Use cheap models, and set spend limits in each provider's console |

## Tear down

`./backup.sh` if you might come back, then `sudo docker compose down && rm -rf data`. Delete the VM **and its boot disk** in the cloud console.
