# Server

Ein ModLight-Server hält deine Modelle für Agenten erreichbar, auch wenn dieser Mac aus ist, etwa für n8n, einen Agenten auf einem anderen Rechner oder ein Team. Er läuft als ein Container auf einem VPS, einem NAS oder mit Coolify. ModLight auf dem Mac steuert ihn: Modelle anlegen, starten, Limits setzen, Zugangsschlüssel vergeben. Laufen muss die App dafür nicht.

![Ein Server in der Übersicht](screenshots/de/overview-server.png)

## Server aufsetzen

Auf einem Server mit Docker installiert ein Befehl den ModLight-Server und zeigt alles, was du zum Koppeln brauchst:

```bash
curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_LANG=de sh
```

Er lädt das aktuelle Image, startet den Server, wartet, bis er antwortet, und zeigt den Kasten „MODLIGHT-SERVER – VERBINDUNG“. Ein erneuter Aufruf aktualisiert den Server; Kopplung und Modelle bleiben.

Alternativ steht unter „Server hinzufügen …“ → „Wie richte ich einen Server ein?“ eine fertige `docker-compose.yml`. `docker compose up -d` startet sie im Hintergrund und zeigt vom Server selbst nichts an. Danach zeigt `docker compose exec modlight modlight-info` den Kasten; er steht auch im Log des Servers (`docker compose logs modlight`, in Coolify unter Logs, oder `modlight-info` im Terminal des Containers). Solange kein Mac gekoppelt ist, ersetzt `modlight-info` einen abgelaufenen Code durch einen neuen. Darin stehen die Adresse, die du in ModLight einträgst, und der Kopplungscode. Der Code gilt einmal und 30 Minuten lang, auch über einen Neustart hinweg. `docker exec <container> modlight-code` erzeugt einen neuen, etwa für einen weiteren Mac oder wenn der erste abgelaufen ist (in Coolify im Terminal des Containers).

Die Adresse nimmt der Kasten aus der Domain, die Coolify dem Dienst gibt, oder aus `PUBLIC_URL` bei einem eigenen Reverse Proxy. Ist `HOST_IP` auf die Adresse des Rechners im lokalen Netz gesetzt, steht auch die lokale Adresse dort. Einmal fragt er die öffentliche IP des Servers ab, als Hilfe beim Einrichten einer Domain; `PUBLIC_IP_LOOKUP=false` schaltet das ab.

**Port.** Der Server ist auf Port 7636 seines Rechners erreichbar, den kein verbreiteter Dienst benutzt. Ist 7636 belegt, nimmt der Befehl den nächsten freien Port, und der Kasten zeigt ihn an. Mit `MODLIGHT_PORT=7700` vor `sh` bestimmst du ihn selbst. Server, die vor Version 0.17 installiert wurden, bleiben auf Port 8080. Zum Umziehen rufst du den Befehl in ihrem Ordner mit `MODLIGHT_PORT=7636` vor `sh` auf und änderst danach die Adresse in ModLight unter „Server-Einstellungen“. Hinter einer Domain oder ModLight Cloud ändert sich nichts.

**Sprache.** Was der Server in seinem Container ausgibt, erscheint auf Deutsch oder Englisch. `MODLIGHT_LANG=de` oder `en` im Befehl oder in der Compose-Datei legt das fest. Ohne diese Angabe richtet er sich nach der App, die mit ihm gekoppelt ist; bis dahin ist der Kasten englisch, mit einer Zeile dazu, wie er auf Deutsch erscheint. `docker exec <container> modlight-info de` (oder `en`) zeigt den Kasten in dieser Sprache und merkt sie sich.

Bevor der Server aus dem Internet erreichbar ist, braucht er eine https-Adresse. In Coolify trägst du dafür eine Domain für den Dienst ein, sonst stellst du einen Reverse Proxy wie Caddy davor. ModLight verbindet sich nur mit https-Adressen. Ausnahmen sind dieser Mac und das lokale Netz, dort warnt ModLight, dass die Verbindung unverschlüsselt ist.

Ohne öffentliche IP-Adresse, Domain oder offenen Port gibt ModLight Cloud (siehe eigene Hilfeseite) dem Server eine https-Adresse bei modlight.cloud, über einen Tunnel, den der Server selbst aufbaut.

## Koppeln

In der Seitenleiste unter „ModLight“ → „Server hinzufügen …“ gibst du die Adresse und den Kopplungscode ein. Danach erscheint der Server als eigener Abschnitt in der Seitenleiste. Wer nur einen Server nutzt, wählt im Willkommensbildschirm „Ich nutze einen ModLight-Server …“; dieser Mac braucht dann keinen eigenen RunPod-Schlüssel.

Direkt nach dem Koppeln bietet ModLight an, die Einrichtung dieses Macs mitzunehmen: die Schlüssel für RunPod, Venice und Hetzner und den Hugging-Face-Token, Währung, Ausgabenlimits und Regeln sowie Modelle mit ihren Pods. Ein Modell zieht mit Pod und behaltener Festplatte um, es wird also nichts neu geladen, und ein laufendes läuft weiter. Danach verlässt es diesen Mac. Dasselbe gibt es unter „Server-Einstellungen“ → „Von diesem Mac übernehmen …“ und für ein einzelnes Modell in seinem Kontextmenü unter „An Server übergeben“.

![Von diesem Mac übernehmen](screenshots/de/server-transfer.png)

Der Server bezahlt seine Pods mit dem RunPod-API-Schlüssel und seine API-Modelle mit den Schlüsseln für Venice und Hetzner. Sie liegen verschlüsselt auf dem Server, ModLight auf dem Mac liest sie nie zurück. Unter „Server-Einstellungen“ stehen dieselben Anbieter wie in den Einstellungen des Macs; über „Einrichten …“ oder „Details …“ trägst du dort einen Schlüssel ein und stellst bei RunPod Notbremse, Standard-Standort und Aufpreis für Ersatzkarten ein. Darunter wählst du Währung und Limits pro Tag und Monat des Servers.

![Server-Einstellungen](screenshots/de/server-settings.png)

## Modelle auf dem Server

„Modell hinzufügen …“ im Abschnitt des Servers führt durch dieselben Schritte wie auf dem Mac. Die Kartenliste kommt dabei vom Server. Starten, Stoppen und Verlängern funktionieren wie gewohnt. Im Modell steht „Läuft auf“ mit dem Namen des Servers.

## Agenten verbinden

Agenten, die ein Modell über diesen Mac genutzt haben, verbinden sich nach dem Umzug mit dem Server.

Agenten sprechen mit dem Server über einen eigenen Zugangsschlüssel, nicht über den Schlüssel dieses Macs. Unter „Verbindung“ im Abschnitt des Servers legst du mit „Neuer Zugangsschlüssel …“ einen an, am besten einen pro Agent oder Rechner. Ein Schlüssel lässt sich auf einzelne Modelle beschränken. Der Schlüssel wird nur direkt nach dem Anlegen angezeigt. Kopiere ihn dann, der Server speichert nur einen Fingerabdruck.

Mit dem neuen Schlüssel enthalten die Konfigurationsdateien unter „Konfigurationsdateien für Fortgeschrittene“ alles Nötige. Die Funktionen heißen nach dem Server, bei einem Server „Office“ etwa `claude-modlight-office`. So stehen sie neben denen für diesen Mac.

![Verbindung zu einem Server](screenshots/de/server-connection.png)

## Wenn der Mac aus ist

Der Server stoppt Pods nach denselben Regeln wie der Mac: am Ende von „Läuft bis“, nach dem Leerlauf, an den Ausgabenlimits. Ein gestopptes Modell startet von selbst, wenn ein Agent es anfragt, solange die Limits das zulassen.

Fällt der Server aus, stoppt sich jeder seiner Pods nach der eingestellten Zeit selbst (Standard 15 Minuten). Der Server fasst nur Pods an, die er selbst angelegt hat. Pods dieses Macs und andere Pods in deinem RunPod-Konto bleiben unberührt.

Beendest du ModLight auf dem Mac, laufen die Modelle auf dem Server weiter. „Server entfernen …“ in den Server-Einstellungen lässt ModLight den Server vergessen. Die Modelle dort laufen nach den Regeln des Servers weiter.
