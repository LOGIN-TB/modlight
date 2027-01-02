# Server

Ein ModLight-Server hält deine Modelle für Agenten erreichbar, auch wenn dieser Mac aus ist, etwa für n8n, einen Agenten auf einem anderen Rechner oder ein Team. Er läuft als ein Container auf einem VPS, einem NAS oder mit Coolify. ModLight auf dem Mac steuert ihn: Modelle anlegen, starten, Limits setzen, Schlüssel vergeben. Laufen muss die App dafür nicht.

![Ein Server in der Übersicht](screenshots/de/overview-server.png)

## Server aufsetzen

Auf einem Server mit Docker installiert ein Befehl den ModLight-Server und zeigt alles, was du zum Koppeln brauchst:

```bash
curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_LANG=de sh
```

Er lädt das aktuelle Image, startet den Server, wartet, bis er antwortet, und zeigt den Kasten „MODLIGHT-SERVER – VERBINDUNG“. Ein erneuter Aufruf aktualisiert den Server; Kopplung und Modelle bleiben.

Alternativ steht unter „Server hinzufügen …“ → „Wie richte ich einen Server ein?“ eine fertige `docker-compose.yml`. `docker compose up -d` startet sie im Hintergrund und zeigt vom Server selbst nichts an. Danach zeigt `docker compose exec modlight modlight-info` den Kasten; er steht auch im Log des Servers (`docker compose logs modlight`, in Coolify unter Logs, oder `modlight-info` im Terminal des Containers). Solange kein Mac gekoppelt ist, ersetzt `modlight-info` einen abgelaufenen Code durch einen neuen. Darin stehen die Adresse, die du in ModLight einträgst, und der Kopplungscode. Der Code gilt einmal und 30 Minuten lang, auch über einen Neustart hinweg. `docker exec <container> modlight-code` erzeugt einen neuen, etwa für einen weiteren Mac oder wenn der erste abgelaufen ist (in Coolify im Terminal des Containers).

Die Adresse nimmt der Kasten aus der Domain, die Coolify dem Dienst gibt, oder aus `PUBLIC_URL` bei einem eigenen Reverse Proxy. Ist `HOST_IP` auf die Adresse des Rechners im lokalen Netz gesetzt, steht auch die lokale Adresse dort. Einmal fragt er die öffentliche IP des Servers ab, als Hilfe beim Einrichten einer Domain; `PUBLIC_IP_LOOKUP=false` schaltet das ab.

**Port.** Der Server ist auf Port 7636 seines Rechners erreichbar, den kein verbreiteter Dienst benutzt. Ist 7636 belegt, nimmt der Befehl den nächsten freien Port, und der Kasten zeigt ihn an. Mit `MODLIGHT_PORT=7700` vor `sh` bestimmst du ihn selbst. Server, die vor Version 0.17 installiert wurden, bleiben auf Port 8080. Zum Umziehen rufst du den Befehl in ihrem Ordner mit `MODLIGHT_PORT=7636` vor `sh` auf und änderst danach die Adresse in ModLight unter „Geräte“ auf der Seite des Servers bei „Erweitert“. Hinter einer Domain oder ModLight Cloud ändert sich nichts.

**Sprache.** Was der Server in seinem Container ausgibt, erscheint auf Deutsch oder Englisch. `MODLIGHT_LANG=de` oder `en` im Befehl oder in der Compose-Datei legt das fest. Ohne diese Angabe richtet er sich nach der App, die mit ihm gekoppelt ist; bis dahin ist der Kasten englisch, mit einer Zeile dazu, wie er auf Deutsch erscheint. `docker exec <container> modlight-info de` (oder `en`) zeigt den Kasten in dieser Sprache und merkt sie sich.

Bevor der Server aus dem Internet erreichbar ist, braucht er eine https-Adresse. In Coolify trägst du dafür eine Domain für den Dienst ein, sonst stellst du einen Reverse Proxy wie Caddy davor. ModLight verbindet sich nur mit https-Adressen. Ausnahmen sind dieser Mac und das lokale Netz, dort warnt ModLight, dass die Verbindung unverschlüsselt ist.

Ohne öffentliche IP-Adresse, Domain oder offenen Port gibt ModLight Cloud (siehe eigene Hilfeseite) dem Server eine https-Adresse bei modlight.cloud, über einen Tunnel, den der Server selbst aufbaut.

## Koppeln

Klick unter „Geräte“ auf „Server hinzufügen …“ und gib die Adresse und den Kopplungscode ein. Danach hat der Server unter „Geräte“ eine eigene Seite, und seine Modelle stehen unter „Modelle“ bei denen dieses Macs. Wer nur einen Server nutzt, wählt im Willkommensbildschirm „Ich nutze einen ModLight-Server …“; dieser Mac braucht dann keinen eigenen RunPod-Schlüssel.

Direkt nach dem Koppeln bietet ModLight an, die Einrichtung dieses Macs mitzunehmen: die Schlüssel für RunPod, Venice und Hetzner und den Hugging-Face-Token, Währung, Ausgabenlimits und Regeln sowie Modelle mit ihren Pods. Ein Modell zieht mit Pod und behaltener Festplatte um, es wird also nichts neu geladen, und ein laufendes läuft weiter. Danach verlässt es diesen Mac. Dasselbe gibt es auf der Seite des Servers unter „Einrichtung dieses Macs übernehmen“ und für ein einzelnes Modell in seinem Kontextmenü unter „An Server übergeben“.

![Von diesem Mac übernehmen](screenshots/de/server-transfer.png)

Der Server bezahlt seine Pods mit einem eigenen RunPod-Schlüssel und seine fertigen Modelle mit den Schlüsseln für Venice und Hetzner. Sie liegen verschlüsselt auf dem Server, ModLight auf dem Mac liest sie nie zurück. Die Seite des Servers unter „Geräte“ ist aufgebaut wie die dieses Macs und zeigt dieselben Anbieter; über „Einrichten …“ oder „Details …“ trägst du dort einen Schlüssel ein und stellst bei RunPod Notbremse, Standard-Standort und Aufpreis für Ersatzkarten ein. Darunter stehen seine Regeln. Währung und Limits pro Tag und Monat stellst du unter „Kosten“ ein.

![Die Seite des Servers unter „Geräte“](screenshots/de/server-settings.png)

## Modelle auf dem Server

„Modell hinzufügen …“ unter „Modelle“ fragt zuerst „Läuft auf“. Wähle dort den Server; die weiteren Schritte sind dieselben wie für den Mac, und die Kartenliste kommt vom Server. Starten, Stoppen und Verlängern funktionieren wie gewohnt. Im Modell steht „Läuft auf“ mit dem Namen des Servers.

## Agenten verbinden

Agenten, die ein Modell über diesen Mac genutzt haben, verbinden sich nach dem Umzug mit dem Server.

Agenten sprechen mit dem Server über einen eigenen Schlüssel, nicht über den dieses Macs. Wähle unter „Agenten“ ein Modell auf dem Server und dann in Schritt 3 den Schlüssel, oder erstelle dort einen neuen, am besten einen pro Agent oder Rechner. Ein Schlüssel lässt sich auf einzelne Modelle beschränken. Der Server speichert nur einen Fingerabdruck. Dieser Mac merkt sich die Schlüssel, die du auf ihm erstellst oder einträgst, in seinem Schlüsselbund; mehr dazu unter „Agent verbinden“.

Der fertige Text darunter enthält dann den gewählten Schlüssel. Die Funktionen heißen nach dem Server, bei einem Server „Office“ etwa `claude-modlight-office`. So stehen sie neben denen für diesen Mac.

![Einen Agenten mit einem Server verbinden](screenshots/de/server-connection.png)

## Wenn der Mac aus ist

Der Server stoppt Pods nach denselben Regeln wie der Mac: am Ende von „Läuft bis“, nach dem Leerlauf, an den Ausgabenlimits. Ein gestopptes Modell startet von selbst, wenn ein Agent es anfragt, solange die Limits das zulassen. Mit einem Zeitplan (siehe „Kosten und Sicherheit“) ist es schon vor der ersten Anfrage bereit.

Fällt der Server aus, stoppt sich jeder seiner Pods nach der eingestellten Zeit selbst (Standard 15 Minuten). Der Server fasst nur Pods an, die er selbst angelegt hat. Pods dieses Macs und andere Pods in deinem RunPod-Konto bleiben unberührt.

Beendest du ModLight auf dem Mac, laufen die Modelle auf dem Server weiter. „Entfernen …“ auf der Seite des Servers lässt ModLight den Server vergessen. Die Modelle dort laufen nach den Regeln des Servers weiter.
