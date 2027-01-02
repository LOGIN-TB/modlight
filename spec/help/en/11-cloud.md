# ModLight Cloud

ModLight Cloud makes a ModLight server reachable from anywhere at an address of its own, such as `https://blue-falcon.modlight.cloud`. The server does not need a public IP address, an open port, a domain or a reverse proxy. It opens the connection to modlight.cloud itself, so it works on a NAS at home, in a homelab or on a VPS. ModLight Cloud is an optional yearly subscription; ModLight itself stays free and open source.

## How it works

The server builds a WireGuard tunnel to modlight.cloud. Requests to its address arrive there over https and go through the tunnel to the server. The tunnel only accepts connections to the server itself. It does not reach other devices in your network, and the server needs no extra rights in Docker for it.

Agents keep using the access keys you create in ModLight. The key is checked on your server, not at modlight.cloud.

## Connect

1. In ModLight, open the server's settings and click "Connect to ModLight Cloud…". The browser opens modlight.ai.
2. Sign in there or create an account. Without a subscription, you book it at this point.
3. The page shows the server's name and a comparison code. If ModLight shows the same code, click "Connect".
4. Go back to ModLight. After about half a minute the address appears there, and "Tunnel" shows "Connected".

A request is valid for 15 minutes. After that, click "Connect to ModLight Cloud…" again. If your subscription covers several servers, you choose the address on the page. If another server is already connected under it, the page says so before you confirm: the address then moves to the new one.

## Connect with a code

A server also takes an activation code from your account at [modlight.ai](https://modlight.ai/account/). It looks like `MLC-XXXXX-XXXXX-XXXXX-X`. In the app, enter it under "I have an activation code". Without the app, run the command in the server's container:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

With the installer, put the code in front of it: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… sh`. In Docker Compose or Coolify, the variable `MODLIGHT_CLOUD_CODE` activates the server once on its first start.

`docker exec <container> modlight-cloud status` shows the address, the subscription and the tunnel.

## Connect agents through the cloud

Under "Connection" of the server, "Agents connect" chooses "From anywhere (ModLight Cloud)". The address and the configuration files then use the cloud address, for example `https://blue-falcon.modlight.cloud/v1` for OpenCode and Codex. Claude Code uses the address without `/v1`.

"Use This Address in This App" in the server's settings makes this Mac reach the server through ModLight Cloud too, also away from home. The pairing stays.

## Connect this Mac

From version 0.17, ModLight on the Mac can take an address itself, without a server. It is off until you connect it.

1. Open Settings → Network & Access. Under "ModLight Cloud on this Mac", click "Connect to ModLight Cloud…" and confirm in the browser as for a server. An activation code works too.
2. Under "Connection" you then find "From anywhere (ModLight Cloud)" with the address and a key of its own. Enter both in the agent away from this Mac. The ModLight key for this Mac is not accepted there.

Only this Mac's models are reachable. Settings, your ModLight servers and other devices in your network are not.

- **Starting pods:** "Requests from anywhere may start pods" is off at first. A stopped pod then stays stopped until you start it on the Mac. API models answer either way. Your spending limits apply to all requests together.
- **Switch off:** "Reachable from anywhere" ends the tunnel and keeps the address for later.
- **New key:** "Create New Key…" replaces the key for access from anywhere, for example after you lost a laptop.

This Mac answers only while it is awake and ModLight is running. For models that should be reachable around the clock, connect a ModLight server in Docker. The Mac counts like a server in the subscription: one address belongs to one device, and connecting the Mac with a server's address moves the address to the Mac.

## Subscription and disconnect

The server reports to modlight.cloud every six hours. If a payment is open, the address keeps working for a few more days. When the subscription ends, the address stops working; the server itself and everything on it keep running and stay reachable in your network.

One subscription can cover several servers, each with its own address and its own activation code. You add further servers in your account at [modlight.ai](https://modlight.ai/account/) and cancel them there one by one. Connecting another server with the same address moves the address there; the first one then shows "Activated elsewhere". Connecting from the app also makes a new activation code for this address; the previous one stops working. "Disconnect…" ends the tunnel and deletes the server's tunnel keys. You manage the subscription in your account.

## Privacy

The connection is encrypted with https up to modlight.cloud and from there with WireGuard through the tunnel. Because https ends at modlight.cloud, requests pass through it unencrypted for a moment. modlight.cloud does not store their content; it keeps the address, the ModLight version and the times of the reports. When you connect from the app, modlight.ai receives the name of the server or the Mac for the confirmation page and forgets it after 15 minutes. Who wants no service in between can keep using their own domain with a reverse proxy instead.
