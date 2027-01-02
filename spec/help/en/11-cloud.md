# ModLight Cloud

ModLight Cloud makes a ModLight server reachable from anywhere at an address of its own, such as `https://blue-falcon.modlight.cloud`. The server does not need a public IP address, an open port, a domain or a reverse proxy. It opens the connection to modlight.cloud itself, so it works on a NAS at home, in a homelab or on a VPS. ModLight Cloud is an optional yearly subscription; ModLight itself stays free and open source.

## How it works

The server builds a WireGuard tunnel to modlight.cloud. Requests to its address arrive there over https and go through the tunnel to the server. The tunnel only accepts connections to the server itself. It does not reach other devices in your network, and the server needs no extra rights in Docker for it.

Agents keep using the access keys you create in ModLight. The key is checked on your server, not at modlight.cloud.

## One address, one device

Everything about it is in the app on the left under "ModLight Cloud": this Mac and every server you added to ModLight, each with its address and status. An address always belongs to exactly one device. You can move it to another one at any time.

## Connect

1. In ModLight, open "ModLight Cloud" on the left and click "Connect to ModLight Cloud…" at the device. The browser opens modlight.ai.
2. Sign in there or create an account. Without a subscription, you book it at this point.
3. The page shows the device's name and a comparison code. If ModLight shows the same code, click "Connect". With several addresses, you choose one first.
4. Go back to ModLight. After about half a minute the address appears there with the status "Connected".

A request is valid for 15 minutes. After that, click "Connect to ModLight Cloud…" again.

If ModLight does not reach a server right now, it shows a command after you confirm. Run it on the computer the server runs on. ModLight then finds the server by itself.

## Move

Click "Move to Another Device" at the connected device and choose the new one. Confirm in the browser. The previous device is disconnected by itself; you need not disconnect it first. If the new device is not in this app, connect it there and choose the same address in the browser.

Agents keep using the same address, but need a key from the new device.

## Disconnect and connect again

"Disconnect…" ends the tunnel and deletes the device's tunnel keys. The address stays yours and is free. "Connect to ModLight Cloud…" connects the same or another device with it again.

If ModLight knows a server only by its cloud address, the app no longer reaches it after disconnecting. So it asks for the server's own address first, such as `http://localhost:7636` or `http://192.168.1.20:8080`. You can enter it at any time under "ModLight Cloud" or in the server's settings at "Address". The pairing stays.

## Connect with a code

A server also takes an activation code from your account at [modlight.ai](https://modlight.ai/account/). It looks like `MLC-XXXXX-XXXXX-XXXXX-X`. In the app, enter it under "I have an activation code". Without the app, run the command in the server's container:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

With the installer, put the code in front of it: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… MODLIGHT_LANG=en sh`. In Docker Compose or Coolify, the variable `MODLIGHT_CLOUD_CODE` activates the server once on its first start.

`docker exec <container> modlight-cloud status` shows the address, the subscription and the tunnel.

## Connect agents through the cloud

Under "Connection" of the server, "Agents connect" chooses "From anywhere (ModLight Cloud)". The address and the configuration files then use the cloud address, for example `https://blue-falcon.modlight.cloud/v1` for OpenCode and Codex. Claude Code uses the address without `/v1`.

The app itself uses the server's own address first. If the server does not answer there, for example away from home, the app takes the cloud address by itself.

## Connect this Mac

From version 0.17, ModLight on the Mac can take an address itself, without a server. It is off until you connect it.

1. Open "ModLight Cloud" on the left. Under "This Mac", click "Connect to ModLight Cloud…" and confirm in the browser as for a server. An activation code works too.
2. Under "Connection" you then find "From anywhere (ModLight Cloud)" with the address and a key of its own. Enter both in the agent away from this Mac. The ModLight key for this Mac is not accepted there.

Only this Mac's models are reachable. Settings, your ModLight servers and other devices in your network are not.

- **Starting pods:** "Requests from anywhere may start pods" is off at first. A stopped pod then stays stopped until you start it on the Mac. API models answer either way. Your spending limits apply to all requests together.
- **Switch off:** "Reachable from anywhere" ends the tunnel and keeps the address for later.
- **New key:** "Create New Key…" replaces the key for access from anywhere, for example after you lost a laptop.

This Mac answers only while it is awake and ModLight is running. For models that should be reachable around the clock, connect a ModLight server in Docker. The Mac counts like a server in the subscription.

## Subscription

A connected device reports to modlight.cloud at least every six hours. If a payment is open, the address keeps working for a few more days. When the subscription ends, the address stops working; a server and everything on it keep running and stay reachable in your network.

One subscription can cover several addresses, one for each device. You add further addresses in your account at [modlight.ai](https://modlight.ai/account/) and cancel them there one by one. It also shows which device has which address right now. Connecting from the app makes a new activation code for this address; the previous one stops working.

## Privacy

The connection is encrypted with https up to modlight.cloud and from there with WireGuard through the tunnel. Because https ends at modlight.cloud, requests pass through it unencrypted for a moment. modlight.cloud does not store their content; it keeps the address, the ModLight version and the times of the reports. When you connect from the app, modlight.ai receives the name of the server or the Mac for the confirmation page. If you confirm, your account keeps it until you disconnect the device or move the address. Who wants no service in between can keep using their own domain with a reverse proxy instead.
