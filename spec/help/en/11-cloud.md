# ModLight Cloud

ModLight Cloud makes a ModLight server reachable from anywhere at an address of its own, such as `https://blue-falcon.modlight.cloud`. The server does not need a public IP address, an open port, a domain or a reverse proxy. It opens the connection to modlight.cloud itself, so it works on a NAS at home, in a homelab or on a VPS. ModLight Cloud is an optional yearly subscription; ModLight itself stays free and open source.

## How it works

The server builds a WireGuard tunnel to modlight.cloud. Requests to its address arrive there over https and go through the tunnel to the server. The tunnel only accepts connections to the server itself. It does not reach other devices in your network, and the server needs no extra rights in Docker for it.

Agents keep using the access keys you create in ModLight. The key is checked on your server, not at modlight.cloud.

## Activate

1. Book ModLight Cloud at [modlight.ai](https://modlight.ai) and copy the activation code from your account at modlight.cloud. It looks like `MLC-XXXXX-XXXXX-XXXXX-X`.
2. In ModLight, open the server's settings, enter the code under "ModLight Cloud" and click "Activate".
3. After about half a minute the address appears there, and "Tunnel" shows "Connected".

Without the app, run the command in the server's container:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

With the installer, put the code in front of it: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… sh`. In Docker Compose or Coolify, the variable `MODLIGHT_CLOUD_CODE` activates the server once on its first start.

`docker exec <container> modlight-cloud status` shows the address, the subscription and the tunnel.

## Connect agents through the cloud

Under "Connection" of the server, "Agents connect" chooses "From anywhere (ModLight Cloud)". The address and the configuration files then use the cloud address, for example `https://blue-falcon.modlight.cloud/v1` for OpenCode and Codex. Claude Code uses the address without `/v1`.

"Use This Address in This App" in the server's settings makes this Mac reach the server through ModLight Cloud too, also away from home. The pairing stays.

## Subscription and disconnect

The server reports to modlight.cloud every six hours. If a payment is open, the address keeps working for a few more days. When the subscription ends, the address stops working; the server itself and everything on it keep running and stay reachable in your network.

One subscription can cover several servers, each with its own address and its own activation code. You add further servers in your account at [modlight.ai](https://modlight.ai/account/) and cancel them there one by one. Entering a server's code on another server moves the address there; the first one then shows "Activated elsewhere". "Disconnect…" ends the tunnel and deletes the server's tunnel keys. You manage the subscription in your account.

## Privacy

The connection is encrypted with https up to modlight.cloud and from there with WireGuard through the tunnel. Because https ends at modlight.cloud, requests pass through it unencrypted for a moment. modlight.cloud does not store their content; it keeps the address, the ModLight version and the times of the reports. Who wants no service in between can keep using their own domain with a reverse proxy instead.
