# ModLight Cloud

Mit ModLight Cloud ist ein ModLight-Server von überall unter einer eigenen Adresse erreichbar, etwa `https://blue-falcon.modlight.cloud`. Der Server braucht dafür keine öffentliche IP-Adresse, keinen offenen Port, keine Domain und keinen Reverse Proxy. Er baut die Verbindung zu modlight.cloud selbst auf. Das funktioniert auf einem NAS zu Hause, im Homelab oder auf einem VPS. ModLight Cloud ist ein optionales Jahresabo; ModLight selbst bleibt kostenlos und Open Source.

## So funktioniert es

Der Server baut einen WireGuard-Tunnel zu modlight.cloud auf. Anfragen an seine Adresse kommen dort per https an und gehen durch den Tunnel zum Server. Der Tunnel nimmt nur Verbindungen zum Server selbst an. Andere Geräte in deinem Netz erreicht er nicht, und der Server braucht dafür keine zusätzlichen Rechte in Docker.

Agenten nutzen weiter die Schlüssel, die du in ModLight anlegst. Geprüft wird der Schlüssel auf deinem Server, nicht bei modlight.cloud.

## Eine Adresse, ein Gerät

In der App steht das auf der Seite jedes Geräts: Öffne „Geräte“, wähle diesen Mac oder einen Server und schau unter „Von überall (ModLight Cloud)“. Dort stehen Adresse und Status. Eine Adresse gehört immer zu genau einem Gerät. Du kannst sie jederzeit auf ein anderes umziehen.

## Verbinden

1. Öffne in ModLight unter „Geräte“ das Gerät und klick auf „Mit ModLight Cloud verbinden …“. Der Browser öffnet modlight.ai.
2. Melde dich dort an oder leg ein Konto an. Hast du noch kein Abo, buchst du es an dieser Stelle.
3. Die Seite zeigt den Namen des Geräts und einen Vergleichscode. Steht in ModLight derselbe Code, klick auf „Verbinden“. Hast du mehrere Adressen, wählst du vorher eine aus.
4. Geh zurück zu ModLight. Nach etwa einer halben Minute steht dort die Adresse mit dem Status „Verbunden“.

Eine Anfrage gilt 15 Minuten. Danach klickst du noch einmal auf „Mit ModLight Cloud verbinden …“.

Erreicht ModLight einen Server gerade nicht, zeigt es nach dem Bestätigen einen Befehl. Führ ihn auf dem Rechner aus, auf dem der Server läuft. ModLight findet den Server danach von selbst.

## Umziehen

Klick auf der Seite des verbundenen Geräts auf „Auf anderes Gerät umziehen“ und wähl das neue. Bestätige im Browser. Das bisherige Gerät wird dabei von selbst getrennt, du musst es vorher nicht trennen. Ist das neue Gerät nicht in dieser App, verbinde es dort und wähl im Browser dieselbe Adresse.

Agenten nutzen danach weiter dieselbe Adresse, brauchen aber einen Schlüssel des neuen Geräts.

## Trennen und neu verbinden

„Trennen …“ beendet den Tunnel und löscht die Tunnel-Schlüssel des Geräts. Die Adresse bleibt deine und ist frei. Mit „Mit ModLight Cloud verbinden …“ verbindest du dasselbe oder ein anderes Gerät wieder mit ihr.

Kennt ModLight einen Server nur unter seiner Cloud-Adresse, erreicht die App ihn nach dem Trennen nicht mehr. Sie fragt deshalb vorher nach seiner eigenen Adresse, etwa `http://localhost:7636` oder `http://192.168.1.20:8080`. Du kannst sie jederzeit auf der Seite des Servers unter „Erweitert“ eintragen. Die Kopplung bleibt bestehen.

## Mit einem Code verbinden

Ein Server nimmt auch einen Aktivierungscode aus deinem Konto auf [modlight.ai](https://modlight.ai/account/) an. Er sieht so aus: `MLC-XXXXX-XXXXX-XXXXX-X`. In der App trägst du ihn unter „Ich habe einen Aktivierungscode“ ein. Ohne App geht es mit einem Befehl im Container des Servers:

```bash
docker exec <container> modlight-cloud MLC-XXXXX-XXXXX-XXXXX-X
```

Beim Installer stellst du den Code davor: `curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_CLOUD_CODE=MLC-… MODLIGHT_LANG=de sh`. In Docker Compose oder Coolify aktiviert die Variable `MODLIGHT_CLOUD_CODE` den Server einmal beim ersten Start.

`docker exec <container> modlight-cloud status` zeigt Adresse, Abo und Tunnel.

## Agenten über die Cloud verbinden

Wähle unter „Agenten“ das Modell und bei „Der Agent läuft“ die Option „Irgendwo (ModLight Cloud)“. Im fertigen Text steht dann die Cloud-Adresse, für OpenCode und Codex etwa `https://blue-falcon.modlight.cloud/v1`. Claude Code nimmt die Adresse ohne `/v1`.

Die App selbst nutzt zuerst die eigene Adresse des Servers. Antwortet er dort nicht, etwa unterwegs, nimmt sie von selbst die Cloud-Adresse.

## Diesen Mac verbinden

Ab Version 0.17 kann ModLight auf dem Mac selbst eine Adresse bekommen, ohne Server. Das ist ausgeschaltet, bis du den Mac verbindest.

1. Öffne Geräte → Dieser Mac, klick auf „Mit ModLight Cloud verbinden …“ und bestätige im Browser wie bei einem Server. Ein Aktivierungscode geht auch.
2. Unter „Agenten“ gibt es danach bei „Der Agent läuft“ die Option „Irgendwo (ModLight Cloud)“. Im fertigen Text stehen die Adresse und ein eigener Schlüssel für den Agenten außerhalb dieses Macs. Der ModLight-Schlüssel für diesen Mac wird dort nicht angenommen.

Erreichbar sind nur die Modelle dieses Macs. Einstellungen, deine ModLight-Server und andere Geräte in deinem Netz sind es nicht.

- **Modelle starten:** „Ein Agent von überall darf ein gestopptes Modell starten“ ist zuerst aus. Ein gestopptes Modell bleibt dann gestoppt, bis du es am Mac startest. Fertige Modelle bei Venice und Hetzner antworten in beiden Fällen. Deine Ausgabenlimits gelten für alle Anfragen zusammen.
- **Ausschalten:** „Von überall erreichbar“ beendet den Tunnel und behält die Adresse für später.
- **Neuer Schlüssel:** „Neu erstellen …“ unter „Agenten“ ersetzt den Schlüssel für den Zugriff von überall, etwa wenn ein Laptop verloren ging.

Dieser Mac antwortet nur, solange er wach ist und ModLight läuft. Sollen Modelle rund um die Uhr erreichbar sein, verbinde einen ModLight-Server in Docker. Im Abo zählt der Mac wie ein Server.

## Abo

Ein verbundenes Gerät meldet sich mindestens alle sechs Stunden bei modlight.cloud. Ist eine Zahlung offen, funktioniert die Adresse noch einige Tage. Endet das Abo, funktioniert die Adresse nicht mehr. Ein Server und alles darauf läuft weiter und bleibt in deinem Netz erreichbar.

Ein Abo kann mehrere Adressen umfassen, für jedes Gerät eine. Weitere Adressen fügst du in deinem Konto auf [modlight.ai](https://modlight.ai/account/) hinzu und kündigst sie dort einzeln. Dort siehst du auch, welches Gerät gerade welche Adresse hat. Beim Verbinden aus der App entsteht ein neuer Aktivierungscode für diese Adresse, der bisherige gilt nicht mehr.

## Datenschutz

Die Verbindung ist bis modlight.cloud per https verschlüsselt und von dort per WireGuard durch den Tunnel. Weil https bei modlight.cloud endet, laufen Anfragen dort kurz unverschlüsselt durch. modlight.cloud speichert ihren Inhalt nicht. Gespeichert werden die Adresse, die ModLight-Version und die Zeitpunkte der Meldungen. Verbindest du aus der App, bekommt modlight.ai den Namen des Servers oder des Macs für die Bestätigungsseite. Bestätigst du, speichert dein Konto ihn, bis du das Gerät trennst oder die Adresse umzieht. Wer keinen Dienst dazwischen möchte, nutzt weiter eine eigene Domain mit Reverse Proxy.
