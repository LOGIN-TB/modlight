# Server

A ModLight server keeps your models reachable for agents while this Mac is off: for n8n, an agent on another computer, or a team. It runs as one container on a VPS, a NAS or with Coolify. ModLight on the Mac controls it: adding models, starting them, setting limits, handing out access keys. The app does not have to be running for that.

![A server on the overview](screenshots/en/overview-server.png)

## Set up a server

On a server with Docker, one command installs it and shows everything needed for pairing:

```bash
curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_LANG=en sh
```

It fetches the current image, starts the server, waits until it answers and shows the box "MODLIGHT SERVER – CONNECTION". Run it again to update; pairing and models stay.

Instead, under "Add Server…" → "How do I set up a server?" there is a ready `docker-compose.yml`. `docker compose up -d` starts it in the background and shows nothing of the server itself. Then `docker compose exec modlight modlight-info` shows the box; it is also in the server's log (`docker compose logs modlight`, in Coolify under Logs, or `modlight-info` in the container's terminal). While no Mac is paired, `modlight-info` replaces an expired code with a new one. It shows the address to enter in ModLight and the pairing code. The code works once and for 30 minutes, also across a restart. `docker exec <container> modlight-code` makes a new one, for example for another Mac or when the first one expired (in Coolify in the container's terminal).

The box takes the address from the domain Coolify gives the service, or from `PUBLIC_URL` with your own reverse proxy. With `HOST_IP` set to the machine's address in your network, it also shows the local address. It looks up the server's public IP once, for setting up a domain; `PUBLIC_IP_LOOKUP=false` turns that off.

**Port.** The server is reachable on port 7636 of its machine, which no common service uses. If 7636 is taken, the command picks the next free port and the box shows it. `MODLIGHT_PORT=7700` in front of `sh` chooses one yourself. Servers installed before version 0.17 stay on port 8080. To move one, run the command in its folder with `MODLIGHT_PORT=7636` in front of `sh`, then change the address in ModLight under "Server Settings". Behind a domain or ModLight Cloud nothing changes.

**Language.** What the server prints in its container is in English or German. `MODLIGHT_LANG=en` or `de` in the command or the compose file sets it. Without it, the server follows the app that paired with it, and until then the box is in English with a line on how to read it in German. `docker exec <container> modlight-info en` (or `de`) shows the box in that language and keeps it.

Before the server is reachable from the internet it needs an https address. In Coolify, give the service a domain; elsewhere, put a reverse proxy such as Caddy in front of it. ModLight connects only to https addresses. The exceptions are this Mac and your local network, where ModLight warns that the connection is unencrypted.

Without a public IP address, domain or open port, ModLight Cloud (see its own help page) gives the server an https address under modlight.cloud through a tunnel the server opens itself.

## Pair

In the sidebar under "ModLight" → "Add Server…", enter the address and the pairing code. The server then appears as its own section in the sidebar. If you only use a server, choose "I Use a ModLight Server…" on the welcome screen; this Mac then needs no RunPod key of its own.

Right after pairing, ModLight offers to bring this Mac's setup along: the keys for RunPod, Venice and Hetzner and the Hugging Face token, the currency, spending limits and rules, and models with their pods. A model moves with its pod and kept disk, so nothing is downloaded again, and a running one keeps running. It then leaves this Mac. The same is under "Server Settings" → "Bring This Mac's Setup Along…", and for a single model in its context menu under "Hand Over to Server".

![Bringing this Mac's setup along](screenshots/en/server-transfer.png)

The server pays for its pods with the RunPod API key and for its API models with the Venice and Hetzner keys. They are stored encrypted on the server; ModLight on the Mac never reads them back. "Server Settings" lists the same providers as the Mac's settings: with "Set Up…" or "Details…" you enter a key there and, for RunPod, set the safety stop, the default location and the extra cost for replacement cards. Below you choose the server's currency and its daily and monthly limits.

![Server settings](screenshots/en/server-settings.png)

## Models on the server

"Add Model…" in the server's section goes through the same steps as on the Mac; the GPU list comes from the server. Start, Stop and Extend work as usual. The model shows "Runs on" with the server's name.

## Connect agents

Agents that used a model through this Mac connect to the server after the model moved there.

Agents talk to the server with an access key of their own, not this Mac's key. Under "Connection" in the server's section, create one with "New Access Key…", ideally one per agent or computer. A key can be limited to some models. It is shown only right after it is created; copy it then, because the server keeps only a fingerprint.

With the new key, the files under "Configuration files for experts" contain everything needed. The shell functions are named after the server, for a server named "Office" `claude-modlight-office`, so they sit beside the ones for this Mac.

![Connection to a server](screenshots/en/server-connection.png)

## While the Mac is off

The server stops pods by the same rules as the Mac: at the end of "runs until", after idling, at the spending limits. A stopped model starts by itself when an agent asks for it, as long as the limits allow it.

If the server goes down, each of its pods stops itself after the configured time (15 minutes by default). The server only acts on pods it created itself. This Mac's pods and other pods in your RunPod account are left alone.

When you quit ModLight on the Mac, the models on the server keep running. "Remove Server…" in the server settings makes ModLight forget the server; the models there keep running under the server's rules.
