# ModLight nach Aufgaben statt nach Geräten

Stand 2. Januar 2027. Von Holger freigegeben und für Version 0.17.0 umgebaut. „Heute“ meint in diesem Text den Stand davor.

## Warum es unübersichtlich wurde

Die Seitenleiste ist nach Geräten sortiert. Jeder Server bringt einen eigenen Satz Einträge mit:

- „Verbindung“ und „Kosten“ stehen schon mit einem Server doppelt da, mit zweien dreifach.
- Einstellungen gibt es an drei Stellen: „Einstellungen“, „Server-Einstellungen“ und „ModLight Cloud“.
- Anbieter-Schlüssel stehen für den Mac unter Einstellungen → Anbieter, für einen Server unter Server-Einstellungen.
- Limits stellt man unter „Einstellungen → Kosten & Limits“ ein und sieht sie unter „Kosten“.
- „Von überall erreichbar“ steckt in „Netzwerk & Zugriff“, in den Server-Einstellungen, in „Verbindung“ und auf der Seite „ModLight Cloud“.
- Die Übersicht wiederholt Ausgaben, alle Modelle und die Verbindung, statt zu sagen, was gerade wichtig ist.
- Mit einem Server und drei Modellen hat die Seitenleiste 14 Zeilen. Fünf davon heißen gleich wie eine andere oder fast gleich.

Wer etwas sucht, muss zuerst wissen, auf welchem Gerät es liegt. Die meisten wollen aber ein Modell starten, einen Agenten verbinden oder Kosten sehen.

## Die neue Seitenleiste

Fünf feste Einträge, gleich viele mit keinem, einem oder fünf Servern:

| Eintrag | Die Frage dahinter | Was dort steht |
|---|---|---|
| **Übersicht** | Was läuft, was kostet es? | Laufende Modelle mit Stoppen und Verlängern, heute und dieser Monat, Hinweise, die etwas verlangen |
| **Modelle** | Welche habe ich? | Alle Modelle aller Geräte in einer Liste, mit Gerät als Angabe und Filter; Hinzufügen; Modelle anderer Macs |
| **Agenten** | Wie nutze ich sie? | Drei Schritte: Agent wählen, Modell wählen, fertigen Text kopieren; darunter die Zugangsschlüssel |
| **Kosten** | Was gebe ich aus? | Verlauf und Limits aller Geräte, Limits direkt hier änderbar |
| **Geräte** | Wo läuft ModLight? | Dieser Mac und jeder Server; „Server hinzufügen …“ |

Unten bleibt „Einstellungen“ (⌘,) für das, was die App selbst betrifft: Start bei der Anmeldung, Währung, Updates, Hilfe und Feedback.

## Eine Regel für alles

**Was ein Gerät betrifft, steht beim Gerät. Was die App betrifft, steht in den Einstellungen.**

Jedes Gerät hat dieselbe Seite, ob Mac oder Server:

1. **Erreichbar:** nur dieser Mac, im eigenen Netz, von überall (ModLight Cloud). Port und eigene Adresse unter „Erweitert“.
2. **Anbieter:** RunPod, Venice, Hetzner, Hugging Face mit ihren Schlüsseln.
3. **Regeln:** ob ein Agent ein gestopptes Modell starten darf, Zeitzone.
4. **Gekoppelte Macs**, Setup übernehmen, Entfernen (nur Server).

## Wohin die heutigen Seiten wandern

| Heute | Künftig |
|---|---|
| Verbindung (Mac und je Server) | Agenten; das Gerät ergibt sich aus dem gewählten Modell |
| Kosten (Mac und je Server), Einstellungen → Kosten & Limits | Kosten |
| Server-Einstellungen | Geräte → der Server |
| ModLight Cloud | Geräte → das Gerät → Erreichbar |
| Einstellungen → Netzwerk & Zugriff | Geräte → Dieser Mac → Erreichbar; der ModLight-Schlüssel zu Agenten |
| Einstellungen → Anbieter | Geräte → Dieser Mac → Anbieter |
| Modell hinzufügen … (je Gerät) | Modelle → Hinzufügen; „Läuft auf“ ist ein Feld darin |
| Server hinzufügen … | Geräte |

## Damit man sich sofort zurechtfindet

- **Ein Schritt nach dem anderen.** Solange nichts eingerichtet ist, zeigt die Übersicht nur drei Schritte: Anbieter verbinden, Modell hinzufügen, Agent verbinden. Der nächste hat den einzigen hervorgehobenen Knopf.
- **Erst das Ergebnis, dann die Technik.** Auf der Modellseite stehen Status, Kosten und „Agent verbinden“ oben. Temperaturen, Cache, Kurven und das Log liegen unter „Technische Details“.
- **Ein Wort pro Sache.** „Gerät“ für Mac und Server, „Schlüssel“ für Keys und Tokens, „Agent verbinden“ statt „Verbindung“. „Pod“ nur dort, wo es um RunPod selbst geht.
- **Kürzere Hinweise.** Ein Satz unter einer Einstellung, der Rest hinter dem Info-Knopf und in der Hilfe.
- **Server erst, wenn es einen gibt.** Ohne Server fehlen Filter und Geräteangaben.

## Reihenfolge

Alle Schritte kommen in einem Pull Request, weil die Oberfläche nur als Ganzes sinnvoll zu testen ist:

1. Seitenleiste und „Modelle“ als gemeinsame Liste
2. „Geräte“ mit einer Seite je Gerät, ModLight Cloud darin
3. „Agenten“ in drei Schritten
4. „Kosten“ mit Limits, kürzere Übersicht
5. Erste Schritte, Begriffe, kürzere Texte, Hilfe und Bilder in beiden Sprachen

Engine, Server und gespeicherte Daten bleiben unverändert; umgebaut wird nur die Oberfläche.
