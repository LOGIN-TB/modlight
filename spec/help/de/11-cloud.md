# ModLight Cloud

Mit ModLight Cloud ist ein ModLight-Server von überall unter einer eigenen Adresse erreichbar, etwa `https://blue-falcon.modlight.cloud`. Der Server braucht dafür keine öffentliche IP-Adresse, keinen offenen Port, keine Domain und keinen Reverse Proxy. Er baut die Verbindung zu modlight.cloud selbst auf. Das funktioniert auf einem NAS zu Hause, im Homelab oder auf einem VPS. ModLight Cloud ist ein optionales Jahresabo; ModLight selbst bleibt kostenlos und Open Source.

## So funktioniert es

Der Server baut einen WireGuard-Tunnel zu modlight.cloud auf. Anfragen an seine Adresse kommen dort per https an und gehen durch den Tunnel zum Server. Der Tunnel nimmt nur Verbindungen zum Server selbst an. Andere Geräte in deinem Netz erreicht er nicht, und der Server braucht dafür keine zusätzlichen Rechte in Docker.

Agenten nutzen weiter die Zugangsschlüssel, die du in ModLight anlegst. Geprüft wird der Schlüssel auf deinem Server, nicht bei modlight.cloud.

## Verbinden

1. Öffne in ModLight die Einstellungen des Servers und klick auf „Mit ModLight Cloud verbinden …“. Der Browser öffnet modlight.ai.
2. Melde dich dort an oder leg ein Konto an. Hast du noch kein Abo, buchst du es an dieser Stelle.
3. Die Seite zeigt den Namen des Servers und einen Vergleichscode. Steht in ModLight derselbe Code, klick auf „Verbinden“.
4. Geh zurück zu ModLight. Nach etwa einer halben Minute steht dort die Adresse, und bei „Tunnel“ steht „Verbunden“.

Eine Anfrage gilt 15 Minuten. Danach klickst du noch einmal auf „Mit ModLight Cloud verbinden …“. Umfasst dein Abo mehrere Server, wählst du auf der Seite die Adresse aus. Ist unter ihr schon ein anderer Server verbunden, steht das vor dem Bestätigen da: Die Adresse zieht dann auf den neuen um.

## Mit einem Code verbinden

Ein Server nimmt auch einen Aktivierungscode aus deinem Konto auf [modlight.ai](https://modlight.ai/account/) an. Er sieht so aus: `MLC-XXXXX-XXXXX-XXXXX-X`. In der App trägst du ihn unter „Ich habe einen Aktivierungscode“ ein. Ohne App geht es mit einem Befehl im Container des Servers:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

Beim Installer stellst du den Code davor: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… MODLIGHT_LANG=de sh`. In Docker Compose oder Coolify aktiviert die Variable `MODLIGHT_CLOUD_CODE` den Server einmal beim ersten Start.

`docker exec <container> modlight-cloud status` zeigt Adresse, Abo und Tunnel.

## Agenten über die Cloud verbinden

Unter „Verbindung“ des Servers wählst du bei „Agenten verbinden sich“ die Option „Von überall (ModLight Cloud)“. Adresse und Konfigurationsdateien nutzen dann die Cloud-Adresse, für OpenCode und Codex etwa `https://blue-falcon.modlight.cloud/v1`. Claude Code nimmt die Adresse ohne `/v1`.

Mit „Diese Adresse in dieser App verwenden“ in den Server-Einstellungen erreicht auch dieser Mac den Server über ModLight Cloud, also auch unterwegs. Die Kopplung bleibt bestehen.

## Diesen Mac verbinden

Ab Version 0.17 kann ModLight auf dem Mac selbst eine Adresse bekommen, ohne Server. Das ist ausgeschaltet, bis du den Mac verbindest.

1. Öffne Einstellungen → Netzwerk & Zugang. Klick unter „ModLight Cloud auf diesem Mac“ auf „Mit ModLight Cloud verbinden …“ und bestätige im Browser wie bei einem Server. Ein Aktivierungscode geht auch.
2. Unter „Verbindung“ steht danach „Von überall (ModLight Cloud)“ mit der Adresse und einem eigenen Schlüssel. Trag beides beim Agenten außerhalb dieses Macs ein. Der ModLight-Schlüssel für diesen Mac wird dort nicht angenommen.

Erreichbar sind nur die Modelle dieses Macs. Einstellungen, deine ModLight-Server und andere Geräte in deinem Netz sind es nicht.

- **Pods starten:** „Anfragen von überall dürfen Pods starten“ ist zuerst aus. Ein gestoppter Pod bleibt dann gestoppt, bis du ihn am Mac startest. API-Modelle antworten in beiden Fällen. Deine Ausgabenlimits gelten für alle Anfragen zusammen.
- **Ausschalten:** „Von überall erreichbar“ beendet den Tunnel und behält die Adresse für später.
- **Neuer Schlüssel:** „Neuen Schlüssel erstellen …“ ersetzt den Schlüssel für den Zugriff von überall, etwa wenn ein Laptop verloren ging.

Dieser Mac antwortet nur, solange er wach ist und ModLight läuft. Sollen Modelle rund um die Uhr erreichbar sein, verbinde einen ModLight-Server in Docker. Im Abo zählt der Mac wie ein Server: Eine Adresse gehört zu einem Gerät. Verbindest du den Mac mit der Adresse eines Servers, zieht die Adresse auf den Mac um.

## Abo und Trennen

Der Server meldet sich alle sechs Stunden bei modlight.cloud. Ist eine Zahlung offen, funktioniert die Adresse noch einige Tage. Endet das Abo, funktioniert die Adresse nicht mehr. Der Server selbst und alles darauf läuft weiter und bleibt in deinem Netz erreichbar.

Ein Abo kann mehrere Server umfassen, jeder mit eigener Adresse und eigenem Aktivierungscode. Weitere Server fügst du in deinem Konto auf [modlight.ai](https://modlight.ai/account/) hinzu und kündigst sie dort einzeln. Verbindest du einen anderen Server mit derselben Adresse, wandert sie dorthin; der erste zeigt dann „Anderswo aktiviert“. Beim Verbinden aus der App entsteht außerdem ein neuer Aktivierungscode für diese Adresse, der bisherige gilt nicht mehr. „Trennen …“ beendet den Tunnel und löscht die Tunnel-Schlüssel des Servers. Das Abo verwaltest du in deinem Konto.

## Datenschutz

Die Verbindung ist bis modlight.cloud per https verschlüsselt und von dort per WireGuard durch den Tunnel. Weil https bei modlight.cloud endet, laufen Anfragen dort kurz unverschlüsselt durch. modlight.cloud speichert ihren Inhalt nicht. Gespeichert werden die Adresse, die ModLight-Version und die Zeitpunkte der Meldungen. Verbindest du aus der App, bekommt modlight.ai den Namen des Servers oder des Macs für die Bestätigungsseite und vergisst ihn nach 15 Minuten. Wer keinen Dienst dazwischen möchte, nutzt weiter eine eigene Domain mit Reverse Proxy.
