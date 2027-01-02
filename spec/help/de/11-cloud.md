# ModLight Cloud

Mit ModLight Cloud ist ein ModLight-Server von überall unter einer eigenen Adresse erreichbar, etwa `https://blue-falcon.modlight.cloud`. Der Server braucht dafür keine öffentliche IP-Adresse, keinen offenen Port, keine Domain und keinen Reverse Proxy. Er baut die Verbindung zu modlight.cloud selbst auf. Das funktioniert auf einem NAS zu Hause, im Homelab oder auf einem VPS. ModLight Cloud ist ein optionales Jahresabo; ModLight selbst bleibt kostenlos und Open Source.

## So funktioniert es

Der Server baut einen WireGuard-Tunnel zu modlight.cloud auf. Anfragen an seine Adresse kommen dort per https an und gehen durch den Tunnel zum Server. Der Tunnel nimmt nur Verbindungen zum Server selbst an. Andere Geräte in deinem Netz erreicht er nicht, und der Server braucht dafür keine zusätzlichen Rechte in Docker.

Agenten nutzen weiter die Zugangsschlüssel, die du in ModLight anlegst. Geprüft wird der Schlüssel auf deinem Server, nicht bei modlight.cloud.

## Aktivieren

1. Buche ModLight Cloud auf [modlight.ai](https://modlight.ai) und kopiere den Aktivierungscode aus deinem Konto bei modlight.cloud. Er sieht so aus: `MLC-XXXXX-XXXXX-XXXXX-X`.
2. Öffne in ModLight die Einstellungen des Servers, trag den Code unter „ModLight Cloud“ ein und klick auf „Aktivieren“.
3. Nach etwa einer halben Minute steht dort die Adresse, und bei „Tunnel“ steht „Verbunden“.

Ohne App geht es mit einem Befehl im Container des Servers:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

Beim Installer stellst du den Code davor: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… MODLIGHT_LANG=de sh`. In Docker Compose oder Coolify aktiviert die Variable `MODLIGHT_CLOUD_CODE` den Server einmal beim ersten Start.

`docker exec <container> modlight-cloud status` zeigt Adresse, Abo und Tunnel.

## Agenten über die Cloud verbinden

Unter „Verbindung“ des Servers wählst du bei „Agenten verbinden sich“ die Option „Von überall (ModLight Cloud)“. Adresse und Konfigurationsdateien nutzen dann die Cloud-Adresse, für OpenCode und Codex etwa `https://blue-falcon.modlight.cloud/v1`. Claude Code nimmt die Adresse ohne `/v1`.

Mit „Diese Adresse in dieser App verwenden“ in den Server-Einstellungen erreicht auch dieser Mac den Server über ModLight Cloud, also auch unterwegs. Die Kopplung bleibt bestehen.

## Abo und Trennen

Der Server meldet sich alle sechs Stunden bei modlight.cloud. Ist eine Zahlung offen, funktioniert die Adresse noch einige Tage. Endet das Abo, funktioniert die Adresse nicht mehr. Der Server selbst und alles darauf läuft weiter und bleibt in deinem Netz erreichbar.

Ein Abo kann mehrere Server umfassen, jeder mit eigener Adresse und eigenem Aktivierungscode. Weitere Server fügst du in deinem Konto auf [modlight.ai](https://modlight.ai/account/) hinzu und kündigst sie dort einzeln. Gibst du den Code eines Servers auf einem anderen ein, wandert die Adresse dorthin; der erste zeigt dann „Anderswo aktiviert“. „Trennen …“ beendet den Tunnel und löscht die Tunnel-Schlüssel des Servers. Das Abo verwaltest du in deinem Konto.

## Datenschutz

Die Verbindung ist bis modlight.cloud per https verschlüsselt und von dort per WireGuard durch den Tunnel. Weil https bei modlight.cloud endet, laufen Anfragen dort kurz unverschlüsselt durch. modlight.cloud speichert ihren Inhalt nicht. Gespeichert werden die Adresse, die ModLight-Version und die Zeitpunkte der Meldungen. Wer keinen Dienst dazwischen möchte, nutzt weiter eine eigene Domain mit Reverse Proxy.
